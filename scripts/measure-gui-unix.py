"""Native GUI process-family measurement without an attached visual observer.

Uses wait4 CPU including waited descendants, quarter-second summed RSS/fd samples,
isolated settings, explicit window-state checks at the boundaries and the owned
GUI quit socket. Linux requires an X11 session and xdotool; CI uses private Xvfb.
"""
import argparse
import ctypes as c
import hashlib
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time

import psutil
from resource_policy import assess_current_build, mac_window_matches
from gui_endpoint import require_idle_endpoint
from resource_metrics import mac_family_cpu_seconds, sample_family, descriptor_summary, FamilyAttribution, linux_mapping_report, remaining_family
from shutdown_trace import ShutdownTrace
from sample_macos import sample_owned_process

SECTIONS = ["Overview", "CPU", "Memory", "Storage", "GPU", "Network", "Processes", "Thermals", "Drivers"]


def visible_windows(pid, details=None):
    if sys.platform != "darwin":
        result = subprocess.run(["xdotool", "search", "--onlyvisible", "--pid", str(pid)],
                                capture_output=True, timeout=5)
        if result.returncode not in (0, 1) or result.stderr or len(result.stdout) > 65536:
            raise RuntimeError("X11 window-state query failed")
        return len(result.stdout.splitlines())
    cg = c.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    cf = c.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    cg.CGWindowListCopyWindowInfo.argtypes, cg.CGWindowListCopyWindowInfo.restype = [c.c_uint32, c.c_uint32], c.c_void_p
    for name, args, result in [
        ("CFArrayGetCount", [c.c_void_p], c.c_long),
        ("CFArrayGetValueAtIndex", [c.c_void_p, c.c_long], c.c_void_p),
        ("CFDictionaryGetValue", [c.c_void_p, c.c_void_p], c.c_void_p),
        ("CFNumberGetValue", [c.c_void_p, c.c_int, c.c_void_p], c.c_bool),
        ("CFRelease", [c.c_void_p], None),
    ]:
        function = getattr(cf, name)
        function.argtypes, function.restype = args, result
    class Rect(c.Structure):
        _fields_ = [(field, c.c_double) for field in ("x", "y", "width", "height")]

    cg.CGRectMakeWithDictionaryRepresentation.argtypes = [c.c_void_p, c.POINTER(Rect)]
    cg.CGRectMakeWithDictionaryRepresentation.restype = c.c_bool
    bounds_key = c.c_void_p.in_dll(cg, "kCGWindowBounds").value
    windows = cg.CGWindowListCopyWindowInfo(17, 0)  # On-screen, exclude desktop elements.
    if not windows:
        raise RuntimeError("CoreGraphics window-state query failed")
    keys = [c.c_void_p.in_dll(cg, name).value for name in ("kCGWindowOwnerPID", "kCGWindowLayer")]
    try:
        count = cf.CFArrayGetCount(windows)
        if not 0 <= count <= 16384:
            raise RuntimeError("CoreGraphics window list exceeds its bound")
        found = 0
        for index in range(count):
            row = cf.CFArrayGetValueAtIndex(windows, index)
            values = []
            for key in keys:
                number = cf.CFDictionaryGetValue(row, key)
                value = c.c_int64()
                if not number or not cf.CFNumberGetValue(number, 4, c.byref(value)):
                    raise RuntimeError("CoreGraphics window identity is unavailable")
                values.append(value.value)
            if values == [pid, 0]:  # Normal-level windows owned by this process.
                found += 1
                if details is not None and len(details) < 16:
                    bounds = cf.CFDictionaryGetValue(row, bounds_key)
                    rect = Rect()
                    if bounds and cg.CGRectMakeWithDictionaryRepresentation(bounds, c.byref(rect)):
                        details.append({"width": round(rect.width), "height": round(rect.height)})
        return found
    finally:
        cf.CFRelease(windows)


def check_visibility(pid, report, boundary, hidden, legacy):
    bounds = []
    count = visible_windows(pid, bounds)
    report[f"visible_window_count_at_{boundary}"] = count
    if sys.platform == "darwin":
        report[f"visible_window_sizes_at_{boundary}"] = bounds
        if not legacy and not mac_window_matches(report, boundary, hidden):
            expected = "no visible windows" if hidden else "a monitor window of at least 650 × 420 points"
            raise RuntimeError(f"At {boundary}, expected {expected}, found {count} windows with bounds {bounds}")
    if (count == 0) != hidden:
        raise RuntimeError(f"At {boundary}, requested {report['mode']} mode, found {count} visible windows")


def bundle_files(binary):
    engine = binary.with_name("libsd300_engine.dylib" if sys.platform == "darwin" else "libsd300_engine.so")
    if not engine.is_file():
        raise RuntimeError("Adjacent GUI engine is missing")
    for candidate in (binary.parent.parent / "bin/sd300", binary.with_name("sd300")):
        if candidate.is_file():
            return engine, candidate.resolve()
    raise RuntimeError("Bundle-relative collector CLI is missing")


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


def record_window(report, samples, elapsed, known, attribution):
    """Retain completed-window observations even when orderly shutdown fails."""
    peak = max(row[0] for row in samples)
    window = max(1, len(samples)//10)
    report.update(measured_seconds=elapsed, samples=len(samples),
                  **attribution.report(), rss_gate=peak <= 150, rss_mib_max=peak,
                  **descriptor_summary(samples), process_count_max=max(r[2] for r in samples),
                  observed_process_identities=len(known),
                  rss_last_window_delta=sum(r[0] for r in samples[-window:])/window-sum(r[0] for r in samples[:window])/window)


def record_cpu(report, total, elapsed, startup=0.0):
    """Include shutdown and all waited children. Keep the cold-start figures too."""
    if not (0 <= startup <= total and elapsed > 0):
        raise RuntimeError("Inconsistent family CPU accounting")
    limit = 1 if report["mode"] == "hidden" else 2
    cpu = (total - startup) * 100 / elapsed
    report.update(cpu_percent_one_core=cpu, cpu_gate=cpu <= limit)
    if "startup_elapsed" in report:
        if startup <= 0 or report["startup_elapsed"] < 15 or "launch_window_cpu_percent" not in report:
            raise RuntimeError("Incomplete Mac launch measurement")
        report.update(total_waited_cpu_seconds=total,
                      whole_run_cpu_percent=total * 100 / (elapsed + report["startup_elapsed"]),
                      launch_window_cpu_gate=report["launch_window_cpu_percent"] <= limit)


def main():
    def interrupted(_signal, _frame):
        raise KeyboardInterrupt("Qualification interrupted")
    signal.signal(signal.SIGTERM, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--launcher", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--seconds", type=int, default=45)
    parser.add_argument("--section", choices=SECTIONS, default="Thermals")
    parser.add_argument("--hidden", action="store_true")
    parser.add_argument("--legacy-in-process", action="store_true", help="Qualify the pre-v4 in-process collector topology")
    parser.add_argument("--enforce-gates", action="store_true")
    parser.add_argument("--trace-shutdown", action="store_true", help="Linux-only crash diagnostic; never resource qualification")
    parser.add_argument("--profile-cpu", action="store_true", help="macOS-only native stack attribution; never resource qualification")
    args = parser.parse_args()
    if args.trace_shutdown and (sys.platform != "linux" or args.enforce_gates):
        parser.error("Shutdown tracing requires Linux and cannot enforce resource gates")
    if args.profile_cpu and (sys.platform != "darwin" or args.enforce_gates):
        parser.error("Native stack attribution requires macOS and cannot enforce resource gates")
    if not 20 <= args.seconds <= 60:
        parser.error("Duration must be 20..60 seconds")
    # Keep the full launch in profiler runs. Mac app checks otherwise use
    # the same 15 s startup period as the Windows app, within one minute.
    warmup = 15 if sys.platform == "darwin" and not args.profile_cpu else 0
    if warmup + args.seconds > 60:
        parser.error("Mac startup and measurement together must fit in 60 seconds")
    if args.hidden:
        args.section = "Overview"
    binary = args.binary.resolve(strict=True)
    launcher = args.launcher.resolve(strict=True) if args.launcher else binary
    engine, cli = bundle_files(binary)
    digest = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()
    report = {"schema": 2, "revision": args.revision, "platform": sys.platform, "binary": str(binary),
              "sha256": digest(binary), "engine_sha256": digest(engine), "collector_sha256": digest(cli),
              "launcher_sha256": digest(launcher), "build": "release", "mode": "hidden" if args.hidden else "foreground",
              "section": args.section, "legacy_in_process": args.legacy_in_process,
              "cpu_method": "wait4 user+system including waited descendants; startup/shutdown included; 100% = one logical core",
              "memory_method": "250 ms summed live descendant RSS; shared mappings count per process"}
    if warmup:
        report.update(warmup_seconds=warmup, cpu_method=(
            "Mac family wait4 CPU including shutdown, minus Darwin live and reaped CPU at 15 seconds. "
            "Launch-inclusive CPU reported separately. Memory includes launch."))
    process, result, known = None, None, {}
    stderr_tail = [b""]
    reader = None
    debugger = None
    try:
        with tempfile.TemporaryDirectory(prefix="sd300-gui-resource-") as directory:
            home = Path(directory)
            if sys.platform == "darwin":
                config = home / "Library/Application Support/SD-300"
                endpoint = Path(f"/tmp/sd300-{os.geteuid()}/gui.sock")
                require_idle_endpoint(endpoint)
            else:
                config = home / "config/sd300"
                endpoint = home / "runtime/sd300/gui.sock"
                endpoint.parent.parent.mkdir(mode=0o700)
            config.mkdir(parents=True)
            (config / "settings.json").write_text(json.dumps({"schema_version": 1, "gui": {
                "audience_mode": "user", "last_section": SECTIONS.index(args.section), "tray_enabled": args.hidden,
                "close_to_tray": args.hidden, "launch_at_login": False, "reduced_motion": True}}), encoding="utf-8")
            env = dict(os.environ, HOME=directory, XDG_CONFIG_HOME=str(home / "config"), XDG_RUNTIME_DIR=str(home / "runtime"))
            report["renderer_override"] = env.get("GSK_RENDERER") if env.get("GSK_RENDERER") in ("cairo", "gl") else "none_or_external"
            begin = time.monotonic()
            process = subprocess.Popen([str(launcher)] + (["--startup", "--hidden"] if args.hidden and sys.platform == "darwin" else []),
                                       env=env, start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            def drain():
                while chunk := process.stderr.read(4096):
                    stderr_tail[0] = (stderr_tail[0] + chunk)[-8192:]
            reader = threading.Thread(target=drain, daemon=True)
            reader.start()
            root = psutil.Process(process.pid)
            attribution = FamilyAttribution(process.pid, measure_mac_footprint=sys.platform == "darwin")
            samples = []
            required = set() if args.legacy_in_process else {"slow"} if args.hidden else {"slow", "activity"} if args.section == "Overview" else set() if args.section == "Processes" else {"slow", "activity", "connections", "diagnostics"}
            checked = False
            active_start = begin
            startup_cpu = 0.0
            while time.monotonic() - active_start < args.seconds:
                pid, status, usage = os.wait4(process.pid, os.WNOHANG)
                if pid:
                    process.returncode = os.waitstatus_to_exitcode(status)
                    result = usage
                    raise RuntimeError(f"GUI exited during measurement: {process.returncode}")
                samples.append(sample_family(root, known, attribution))
                if not checked and time.monotonic() - begin >= 15:
                    if args.hidden and sys.platform != "darwin":
                        # Linux intentionally has no tray startup route. Unmap
                        # only this PID's windows to exercise background mode.
                        windows = subprocess.run(["xdotool", "search", "--onlyvisible", "--pid", str(process.pid)],
                                                 capture_output=True, timeout=5)
                        report["visible_before_hide"] = len(windows.stdout.splitlines())
                        if windows.returncode != 0 or windows.stderr or not windows.stdout or len(windows.stdout) > 65536:
                            raise RuntimeError(f"Owned-window discovery before hide failed ({windows.returncode}): {windows.stderr[:2048]!r}")
                        for window in windows.stdout.splitlines():
                            if not window.isdigit():
                                raise RuntimeError("Invalid X11 window identifier")
                            hidden = subprocess.run(["xdotool", "windowunmap", window.decode("ascii")], capture_output=True, timeout=5)
                            if hidden.returncode:
                                raise RuntimeError(f"Owned-window unmap failed ({hidden.returncode}): {hidden.stderr[:2048]!r}")
                        time.sleep(2)
                        report["hidden_method"] = "X11 unmap of owned windows after startup; tray not supported"
                    check_visibility(process.pid, report, "start", args.hidden, args.legacy_in_process)
                    seen = topics(root, cli)
                    report["collector_topics_at_start"] = sorted(seen)
                    if not required <= seen:
                        raise RuntimeError(f"Required collectors are missing: {sorted(required-seen)}")
                    if warmup:
                        startup_cpu = mac_family_cpu_seconds(root)
                        active_start = time.monotonic()
                        report.update(startup_cpu_seconds=startup_cpu, startup_elapsed=active_start - begin)
                    checked = True
                if warmup and "launch_window_cpu_percent" not in report and time.monotonic() - begin >= args.seconds:
                    launch_cpu = mac_family_cpu_seconds(root)
                    duration = time.monotonic() - begin
                    if launch_cpu < startup_cpu:
                        raise RuntimeError("Mac CPU counters went backwards during measurement")
                    report.update(launch_window_seconds=duration, launch_window_cpu_percent=launch_cpu * 100 / duration)
                time.sleep(.25)
            elapsed = time.monotonic() - active_start
            if warmup and "startup_elapsed" not in report:
                raise RuntimeError("Mac startup window incomplete")
            record_window(report, samples, elapsed, known, attribution)
            if sys.platform == "linux":
                report["root_mappings_after_window"] = linux_mapping_report(process.pid)
            check_visibility(process.pid, report, "end", args.hidden, args.legacy_in_process)
            seen = topics(root, cli)
            report["collector_topics_at_end"] = sorted(seen)
            if not required <= seen:
                raise RuntimeError(f"Collectors missing at completion: {sorted(required-seen)}")
            if args.trace_shutdown:
                report["diagnostic_only"] = True
                debugger = ShutdownTrace(process.pid)
            if args.profile_cpu:
                report["diagnostic_only"] = True
                report["native_stack_sample"] = sample_owned_process(process.pid)
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
                connection.settimeout(2)
                connection.connect(str(endpoint))
                connection.sendall(b"quit\n")
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                pid, status, usage = os.wait4(process.pid, os.WNOHANG)
                if pid:
                    process.returncode = os.waitstatus_to_exitcode(status)
                    result = usage
                    break
                time.sleep(.05)
            if debugger:
                report["shutdown_trace"] = debugger.finish()
            report["clean_shutdown"] = False
            if result is not None:
                record_cpu(report, result.ru_utime + result.ru_stime, elapsed, startup_cpu)
            if args.trace_shutdown or args.profile_cpu:
                report["cpu_gate"] = report["rss_gate"] = None
            if result is None or process.returncode != 0:
                raise RuntimeError(f"GUI did not shut down cleanly: {process.returncode}")
            report["remaining_processes"] = remaining_family(known, attribution)
            if report["remaining_processes"]["count"]:
                raise RuntimeError("Owned helper remains after GUI shutdown")
            report["clean_shutdown"] = True
        if args.enforce_gates:
            assess_current_build(report, frontend="gui", hidden=args.hidden, darwin=sys.platform == "darwin", seconds=args.seconds)
    except BaseException as error:
        report.update(passed=False, failure_type=type(error).__name__, failure=str(error))
        report["stderr_tail"] = stderr_tail[0].decode("utf-8", "replace")
        raise
    finally:
        if debugger:
            debugger.close()
        for child in reversed(list(known.values())):
            try:
                if child.is_running():
                    child.kill()
            except psutil.NoSuchProcess:
                pass
        if process is not None and result is None:
            process.kill()
            process.wait(timeout=5)
        if reader:
            reader.join(timeout=2)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(report, indent=2))
    if args.enforce_gates and not report["release_assessment"]["passed"]:
        raise SystemExit("Measured GUI resource gates did not pass")


if __name__ == "__main__":
    main()
