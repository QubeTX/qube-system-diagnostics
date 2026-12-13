"""Shared live-family sampling; optional descriptor access never fabricates zero."""
import ctypes
import errno
import os
import re
import time
from pathlib import Path

import psutil
from resource_policy import MAC_STARTUP_SECONDS


def linux_mapping_totals(contents):
    """Fixed-category RSS totals only; never retain mapping paths/addresses."""
    totals = {}
    category = "anonymous"
    for line in contents.splitlines():
        if re.match(r"^[0-9a-f]+-[0-9a-f]+ ", line):
            fields = line.split(None, 5)
            path = fields[5].lower() if len(fields) == 6 else ""
            if any(name in path for name in ("libllvm", "_dri.so", "libvulkan", "libgl", "libegl", "libgallium")):
                category = "graphics_libraries"
            elif any(name in path for name in ("libgtk", "libgdk")):
                category = "gtk_libraries"
            elif "sd300" in path:
                category = "product_files"
            elif path.startswith("/"):
                category = "other_files"
            elif path.startswith("[stack"):
                category = "stack"
            else:
                category = "anonymous"
        elif line.startswith("Rss:"):
            fields = line.split()
            if len(fields) != 3 or fields[2] != "kB":
                raise ValueError("Unexpected native mapping units")
            totals[category] = totals.get(category, 0) + int(fields[1]) / 1024
    if not totals:
        raise ValueError("No readable mapping counters")
    return totals


def linux_mapping_report(pid):
    try:
        with open(f"/proc/{int(pid)}/smaps", "r", encoding="utf-8") as stream:
            contents = stream.read(8 * 1024 * 1024 + 1)
        if len(contents) > 8 * 1024 * 1024:
            return {"available": False, "reason": "mapping inventory exceeds bound"}
        return {"available": True, "rss_mib_by_backing": linux_mapping_totals(contents),
                "note": "Read after the resource window; anonymous includes runtime allocations and graphics heaps"}
    except (OSError, ValueError):
        return {"available": False, "reason": "mapping inventory unavailable"}


class MacFootprint:
    """Kernel memory charge, including compressed pages, for the same sampled family."""
    class Usage(ctypes.Structure):
        _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [
            (key, ctypes.c_uint64) for key in
            ("user", "system", "pkg_wakeups", "interrupt_wakeups", "pageins", "wired",
             "resident", "physical_footprint", "start", "exit")]

    def __init__(self):
        self.query = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True).proc_pid_rusage
        self.query.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.POINTER(self.Usage)]
        self.query.restype = ctypes.c_int
        self.peak = 0
        self.missing = 0

    def read(self, pid):
        usage = self.Usage()
        if self.query(pid, 0, ctypes.byref(usage)) == 0:
            return usage.physical_footprint
        if ctypes.get_errno() == errno.ESRCH:
            raise psutil.NoSuchProcess(pid)
        self.missing += 1
        return 0

    def report(self):
        return {"footprint_mib_max": self.peak / 2**20, "footprint_unavailable_reads": self.missing,
                "footprint_method": "Summed Darwin ri_phys_footprint sampled with RSS",
                "footprint_gate": self.missing == 0 and 0 < self.peak <= 300 * 2**20}


class MacFamilyUsage(MacFootprint.Usage):
    _fields_ = [(key, ctypes.c_uint64) for key in
                ("child_user", "child_system", "child_pkg", "child_int", "child_page", "child_elapsed")]


def mac_family_cpu_seconds(root):
    """Return CPU seconds for the app, live helpers and reaped children (Darwin RUSAGE_INFO_V1)."""
    # Query the parent first. An exit during traversal can leave some startup
    # work charged to the later interval, but cannot deduct that work twice.
    # proc_pid_rusage returns Mach ticks on Intel and Apple Silicon.
    base = (ctypes.c_uint32 * 2)()
    if ctypes.CDLL(None).mach_timebase_info(ctypes.byref(base)) or not all(base):
        raise RuntimeError("Darwin timebase unavailable")
    kernel = MacFootprint()
    visited = set()

    def ticks(process):
        if process.pid in visited or len(visited) >= 4096:
            raise RuntimeError("Unexpected collector hierarchy")
        visited.add(process.pid)
        usage = MacFamilyUsage()
        if kernel.query(process.pid, 1, ctypes.byref(usage)) != 0:
            if process != root and ctypes.get_errno() == errno.ESRCH:
                return 0
            raise OSError(ctypes.get_errno(), "Cannot measure process CPU")
        clock = usage.user + usage.system + usage.child_user + usage.child_system
        try:
            children = process.children()
        except psutil.NoSuchProcess:
            if process == root:
                raise
            children = []
        return clock + sum(ticks(p) for p in children)

    return ticks(root) * base[0] / base[1] / 1e9



def topics(root, cli):
    values = set()
    for child in root.children(recursive=True):
        try:
            args = child.cmdline()
            if len(args) == 3 and args[1] == "collect-server" and Path(child.exe()).resolve() == cli:
                values.add(args[2])
        except (psutil.NoSuchProcess, psutil.AccessDenied):
            # A protected ping/helper can deny exe inspection. It never proves
            # a collector's presence; required owned workers must still match.
            pass
    return values


def prepare_mac_cpu(report):
    report.update(warmup_seconds=MAC_STARTUP_SECONDS, cpu_method=(
        "Mac family wait4 CPU including shutdown, minus Darwin live and reaped CPU at 15 seconds. "
        "Launch-inclusive CPU reported separately. Memory includes launch."))


def start_mac_cpu_window(report, root, begin):
    """Take the startup reading once, keeping launch and running CPU in the same session."""
    startup = mac_family_cpu_seconds(root)
    now = time.monotonic()
    if not (startup > 0 and now - begin >= MAC_STARTUP_SECONDS) or "startup_elapsed" in report:
        raise RuntimeError("Invalid Mac startup measurement")
    report.update(startup_cpu_seconds=startup, startup_elapsed=now - begin)
    return startup, now


def sample_mac_launch(report, root, begin, seconds):
    """Record the equally long interval from launch without resetting the running clock."""
    if "launch_window_seconds" in report or time.monotonic() - begin < seconds:
        return
    cpu = mac_family_cpu_seconds(root)
    duration = time.monotonic() - begin
    if "startup_cpu_seconds" not in report or cpu < report["startup_cpu_seconds"]:
        raise RuntimeError("Incomplete or inconsistent Mac CPU counters")
    report.update(launch_window_seconds=duration, launch_window_cpu_seconds=cpu,
                  launch_window_cpu_percent=cpu * 100 / duration)


def record_cpu(report, total, elapsed, startup=0.0):
    """Include shutdown and all waited children. Keep the cold-start figures too."""
    if not (0 <= startup <= total and elapsed > 0):
        raise RuntimeError("Inconsistent family CPU accounting")
    limit = 1 if report.get("mode") == "hidden" else 2
    cpu = (total - startup) * 100 / elapsed
    report.update(cpu_percent_one_core=cpu, cpu_gate=cpu <= limit)
    if report.get("warmup_seconds") or "startup_elapsed" in report:
        if (startup <= 0 or report.get("startup_elapsed", 0) < MAC_STARTUP_SECONDS
                or "launch_window_cpu_percent" not in report):
            raise RuntimeError("Incomplete Mac launch measurement")
        report.update(total_waited_cpu_seconds=total,
                      whole_run_cpu_percent=total * 100 / (elapsed + report["startup_elapsed"]),
                      launch_window_cpu_gate=report["launch_window_cpu_percent"] <= limit)


def sample_family(root, known, attribution=None):
    rss = fds = count = footprint = 0
    descriptors_available = True
    roles = {}
    for child in [root, *root.children(recursive=True)]:
        try:
            known[(child.pid, child.create_time())] = child
            memory = child.memory_info().rss  # Denied memory invalidates RSS qualification.
            rss += memory
            count += 1
            if attribution is not None and attribution.footprint is not None:
                footprint += attribution.footprint.read(child.pid)
            if attribution is not None:
                role = attribution.observe(child, memory)
                row = roles.setdefault(role, {"rss_mib": 0, "processes": 0})
                row["rss_mib"] += memory / 2**20
                row["processes"] += 1
            try:
                fds += child.num_fds()
            except psutil.AccessDenied:
                descriptors_available = False
        except psutil.NoSuchProcess:
            pass
    if len(known) > 4096:
        raise RuntimeError("Observed process identities exceed the bounded qualification inventory")
    if attribution is not None and attribution.footprint is not None:
        attribution.footprint.peak = max(attribution.footprint.peak, footprint)
    if attribution is not None and rss > attribution.peak:
        attribution.peak, attribution.peak_roles = rss, roles
    return rss / 2**20, fds if descriptors_available else None, count


def descriptor_summary(samples):
    missing = sum(row[1] is None for row in samples)
    observed = max((row[1] for row in samples if row[1] is not None), default=None)
    return {"fd_count_max": None if missing else observed, "observed_fd_count_max": observed,
            "fd_unavailable_samples": missing}


def remaining_family(known, attribution):
    """Explain shutdown failures without recording executable paths or arguments."""
    rows = []
    for identity, child in known.items():
        try:
            if not child.is_running():
                continue
            row = {"pid": child.pid, "role": attribution.identities.get(identity, {}).get("role", "unknown")}
            for field, read in (("state", child.status), ("parent_pid", child.ppid)):
                try:
                    row[field] = read()
                except psutil.AccessDenied:
                    row[field] = None
            rows.append(row)
        except psutil.NoSuchProcess:
            continue
    return {"count": len(rows), "processes": rows[:32], "truncated": len(rows) > 32}


class FamilyAttribution:
    """Bounded role evidence; total wait4 CPU remains the qualification oracle."""
    def __init__(self, root_pid, measure_mac_footprint=False):
        self.footprint = MacFootprint() if measure_mac_footprint else None
        self.root_pid = root_pid
        self.identities = {}
        self.peak = 0
        self.peak_roles = {}

    def observe(self, child, rss):
        identity = child.pid, child.create_time()
        row = self.identities.get(identity)
        if row is None:
            role = "monitor" if child.pid == self.root_pid else "helper"
            if role == "helper":
                try:
                    args = child.cmdline()
                    if len(args) == 3 and args[1] == "collect-server" and args[2] in ("slow", "activity", "connections", "diagnostics", "static", "drivers", "health"):
                        role = "collector:" + args[2]
                    elif args and os.path.basename(args[0]) in ("ping", "ping6", "diskutil", "ioreg", "system_profiler", "route", "netstat", "ss", "smartctl", "launchctl"):
                        role = "helper:" + os.path.basename(args[0])
                except (psutil.AccessDenied, psutil.NoSuchProcess):
                    pass
            if len(self.identities) >= 4096:
                raise RuntimeError("Role attribution exceeds its bounded inventory")
            row = self.identities[identity] = {"role": role, "cpu": None, "rss": 0}
        row["rss"] = max(row["rss"], rss)
        try:
            cpu = child.cpu_times()
            row["cpu"] = cpu.user + cpu.system
        except (psutil.AccessDenied, psutil.NoSuchProcess):
            pass
        return row["role"]

    def report(self):
        roles = {}
        for row in self.identities.values():
            role = roles.setdefault(row["role"], {"observed_cpu_seconds": 0, "rss_mib_peak_per_process": 0, "cpu_unavailable_identities": 0})
            role["observed_cpu_seconds"] += row["cpu"] or 0
            role["cpu_unavailable_identities"] += row["cpu"] is None
            role["rss_mib_peak_per_process"] = max(role["rss_mib_peak_per_process"], row["rss"] / 2**20)
        return {**(self.footprint.report() if self.footprint is not None else {}),
                "rss_peak_roles": self.peak_roles, "diagnostic_live_role_cost": roles,
                "diagnostic_note": "Role CPU omits work after the final live poll and children that exit between polls; the total wait4 CPU includes waited descendants"}
