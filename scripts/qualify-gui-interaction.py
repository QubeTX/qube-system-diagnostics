"""Drive a release-shaped automation build through real retained-widget input.

This is interaction qualification, never a CPU/RSS benchmark. Only aggregate
timings and authored control names leave the isolated session; snapshots may
contain private process/device names and are not exported.
"""
import argparse
from contextlib import ExitStack
import hashlib
import importlib.util
import json
import os
import plistlib
from pathlib import Path
import re
import signal
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import tomllib

import psutil
from gui_endpoint import require_idle_endpoint
from resource_policy import release_margin_enabled


def timing_verdict(cohorts, product_version, platform):
    """Keep engineering targets visible alongside the version-scoped release bar."""
    known_platform = platform in ("win32", "linux", "darwin")
    goals = {"frame_p95": 16700, "input_p95": 50000, "refresh_max": 100000}
    limits = goals.copy()
    policy = "original-targets"
    if known_platform and product_version in ("4.0.0", "4.0.1"):
        limits.update(frame_p95=100000, input_p95=100000)
        policy = "v4-operator-2026-09-23"
    elif known_platform and release_margin_enabled(product_version):
        limits = {key: value + 2000 for key, value in goals.items()}
        policy = "release-margin"
    inputs = [row for row in cohorts if row["kind"] != "refresh"]
    refreshes = [row for row in cohorts if row["kind"] == "refresh"]
    frame_gate = bool(cohorts) and all(row["frame_work_p95_us"] <= goals["frame_p95"] for row in cohorts)
    input_gate = bool(inputs) and all(row["input_latency_p95_us"] <= goals["input_p95"] for row in inputs)
    refresh_gate = bool(refreshes) and all(row["frame_work_total_max_us"] <= goals["refresh_max"] for row in refreshes)
    release_frame = bool(cohorts) and all(row["frame_work_p95_us"] <= limits["frame_p95"] for row in cohorts)
    release_input = bool(inputs) and all(row["input_latency_p95_us"] <= limits["input_p95"] for row in inputs)
    release_refresh = bool(refreshes) and all(
        row["frame_work_total_max_us"] <= limits["refresh_max"] for row in refreshes)
    return {
        "product_version": product_version,
        "timing_policy": policy, "timing_goals_us": goals, "timing_limits_us": limits,
        "frame_gate": frame_gate, "input_gate": input_gate, "refresh_stall_gate": refresh_gate,
        "release_frame_gate": release_frame, "release_input_gate": release_input,
        "release_refresh_gate": release_refresh,
        "timing_passed": release_frame and release_input and release_refresh,
    }


def mac_page_policy(version):
    # Stable versions after the explicitly scoped 4.2.0 decision.
    return version != "4.2.0" and release_margin_enabled(version)


def mac_live_limits_met(report):
    """Called after validating complete coverage for the requested window sizes."""
    limits = report["timing_limits_us"]
    rows = report["cohorts"]
    return (report.get("release_refresh_elapsed_gate") is True
            and report.get("release_refresh_gate") is True
            and all(row["frame_work_p95_us"] <= limits["frame_p95"]
                    for row in rows if row["kind"] == "refresh")
            and all(row["input_latency_p95_us"] <= limits["input_p95"]
                    for row in rows if row["kind"] == "keyboard"))


def mac_window_fits(view, width, height, *, frame=False):
    """Validate AppKit measurements independently of the requested test size."""
    fields = ("width", "height", "frame_width", "frame_height", "desktop_width", "desktop_height")
    if (not isinstance(view, dict) or view.get("fully_visible") is not True
            or any(type(view.get(key)) is not int or view[key] <= 0 for key in fields)):
        return False
    target = ("frame_width", "frame_height") if frame else ("width", "height")
    return ((view[target[0]], view[target[1]]) == (width, height)
            and view["width"] <= view["frame_width"] <= view["desktop_width"]
            and view["height"] < view["frame_height"] <= view["desktop_height"])


def mac_compact_checks(windows):
    return (isinstance(windows, list) and len(windows) == 2
            and mac_window_fits(windows[0], 650, 420)
            and mac_window_fits(windows[1], 650, 420, frame=True)
            # The same titled window is resized between the two checks.
            and windows[0]["frame_height"] - 420 == 420 - windows[1]["height"]
            and windows[0]["frame_width"] == windows[1]["width"] == 650)


def nearest_rank(values, percent):
    return sorted(values)[(percent * len(values) + 99) // 100 - 1]


def previous_hosted_mac_timing(rows):
    """ADR 0031. Evaluate each validated window, mode and input type independently."""
    limits = {"input_p80": 52_000, "page_median": 52_000, "draw_p80": 18_700,
              "draw_p95": 52_000, "elapsed_p95": 102_000, "maximum": 250_000}
    results = []

    for row in rows:
        refresh = row["kind"] == "refresh"
        key = "refresh_samples" if refresh else "navigation_samples"
        count = 45 if row["kind"] == "navigation" else 20
        work, elapsed = mac_samples(row, key, count)
        metrics = {"elapsed_p95": nearest_rank(elapsed, 95), "maximum": max(max(work), max(elapsed))}
        pages = {}
        if refresh:
            metrics.update(draw_p80=nearest_rank(work, 80), draw_p95=nearest_rank(work, 95))
        else:
            times = {}
            for sample in row[key]:
                times.setdefault(sample["section"], []).append(sample["elapsed_us"])
            pages = {name: nearest_rank(values, 50) for name, values in times.items()}
            metrics.update(input_p80=nearest_rank(elapsed, 80), page_median=max(pages.values()))
        results.append({"kind": row["kind"], "width": row["width"], "mode": row["mode"],
                        "values_us": metrics, "page_medians_us": pages,
                        "failed": [name for name, value in metrics.items() if value > limits[name]]})
    return {"policy": "github-hosted-mac", "limits_us": limits, "groups": results,
            "passed": bool(results) and all(not item["failed"] for item in results)}


def hosted_mac_timing(rows):
    """ADR 0032. Combine the two modes only within the same validated Mac window."""
    limits = {"input_p80": 52_000, "page_majority": 52_000, "draw_p80": 18_700,
              "draw_p95": 52_000, "elapsed_p80": 102_000, "page_median": 102_000,
              "elapsed_p95": 102_000, "action_p99": 250_000, "maximum": 500_000}
    groups = []

    def record(width, mode, kind, count, values, pages=None):
        groups.append({"width": width, "mode": mode, "kind": kind, "count": count,
                       "values_us": values, "page_times_us": pages or {},
                       "failed": [key for key, value in values.items() if value > limits[key]]})

    routes = ("navigation", "keyboard", "refresh")
    modes = ("User mode", "Technician mode")
    expected = {(kind, mode) for kind in routes for mode in modes}
    for width in sorted({row["width"] for row in rows}):
        window = [row for row in rows if row["width"] == width]
        if len(window) != len(expected) or {(r["kind"], r["mode"]) for r in window} != expected:
            raise ValueError(f"Missing or duplicate hosted Mac groups at width {width}")
        elapsed_times = []
        action_times = []
        for kind in routes:
            live = kind == "refresh"
            key = "refresh_samples" if live else "navigation_samples"
            durations = []
            visits = {}
            for row in window:
                if row["kind"] != kind:
                    continue
                work, elapsed = mac_samples(row, key, 45 if kind == "navigation" else 20)
                elapsed_times.extend(elapsed)
                action_times.extend(map(max, work, elapsed))
                durations.extend(work if live else elapsed)
                metrics = {"elapsed_p80": nearest_rank(elapsed, 80)}
                pages = {}
                if not live:
                    by_page = {}
                    for sample in row[key]:
                        name = sample["section"]
                        by_page.setdefault(name, []).append(sample["elapsed_us"])
                        visits.setdefault(name, []).append(sample["elapsed_us"])
                    pages = {name: nearest_rank(times, 50) for name, times in by_page.items()}
                    metrics["page_median"] = max(pages.values())
                record(width, row["mode"], kind, len(elapsed), metrics, pages)
            if live:
                record(width, "Both modes", kind, len(durations),
                       {"draw_p80": nearest_rank(durations, 80), "draw_p95": nearest_rank(durations, 95)})
            else:
                # Requiring a majority prevents one fast mode from hiding a
                # destination that misses the target on every visit in the other.
                majority = {name: sorted(times)[len(times) // 2] for name, times in visits.items()}
                record(width, "Both modes", kind, len(durations),
                       {"input_p80": nearest_rank(durations, 80), "page_majority": max(majority.values())},
                       majority)
        record(width, "Both modes", "all", len(elapsed_times),
               {"elapsed_p95": nearest_rank(elapsed_times, 95),
                "action_p99": nearest_rank(action_times, 99), "maximum": max(action_times)})
    return {"policy": "github-hosted-mac-window", "limits_us": limits, "groups": groups,
            "passed": bool(groups) and all(not item["failed"] for item in groups),
            "previous": previous_hosted_mac_timing(rows)}


def hosted_mac_failure(report, *, previous=False):
    check = report["hosted_timing"]
    if previous:
        check = check["previous"]
    lines = ["Previous hosted Mac limits exceeded (ADR 0031)." if previous else
             "Hosted Mac interaction qualification failed."]
    for row in check["groups"]:
        for name in row["failed"]:
            value = row["values_us"][name]
            limit = check["limits_us"][name]
            detail = ""
            if name in ("page_median", "page_majority"):
                pages = row["page_medians_us" if previous else "page_times_us"]
                detail = " on " + ", ".join(k for k, v in pages.items() if v > limit)
            lines.append(f"{row['width']} {row['mode']} {row['kind']} {name}{detail} "
                         f"{value / 1000:.3f} ms (limit {limit / 1000:g} ms)")
    return "\n".join(lines)


def print_mac_timing(report):
    if "hosted_timing" in report:
        print("Hosted timing:", "passed" if report["hosted_timing"]["passed"] else "failed")
        if not report["hosted_timing"]["previous"]["passed"]:
            print(hosted_mac_failure(report, previous=True))
        if not report["timing_passed"]:
            print("Physical Mac limits exceeded on this hosted Mac:")
            print(interaction_failure(report))


def apply_release_acceptance(report, product_version, platform, *, hosted_mac=False):
    """Keep timing failures visible under explicit, exact-version release decisions."""
    expected = {(kind, width, 760, mode)
                for kind in ("navigation", "keyboard", "refresh")
                for width in (1180, 950)
                for mode in ("User mode", "Technician mode")}
    cohorts = report.get("cohorts", [])
    complete = len(cohorts) == len(expected) and {
        (row.get("kind"), row.get("width"), row.get("height"), row.get("mode"))
        for row in cohorts} == expected
    if platform == "darwin" and mac_page_policy(product_version):
        windows = report.get("compact_windows")
        if isinstance(windows, dict):
            compact_ok = all(mac_compact_checks(windows.get(key)) for key in ("950", "1180"))
        else:
            compact_ok = mac_compact_checks(windows)
        complete = (complete and compact_ok and report.get("rapid_return_verified") is True
                    and all(mac_window_fits(row.get("viewport"), row["width"], 760) for row in cohorts)
                    and report.get("verified_exports") == ["redacted snapshot", "capabilities"])
    report["passed"] = bool(complete and report.get("timing_passed") and report.get("clean_shutdown")
                            and "failure_type" not in report)
    release_exception = {"4.0.2": "ADR-0021-eula-4.0.2",
                         "4.1.0": "ADR-0025-overview-4.1.0"}.get(product_version)
    if product_version == "4.2.0" and platform == "darwin" and complete and "failure_type" not in report:
        # Keyboard cohorts select pages using the real section shortcuts. Drawing
        # the selected page is covered; input latency and live refresh stay gated.
        if (report.get("verified_exports") == ["redacted snapshot", "capabilities"]
                and mac_live_limits_met(report)):
            release_exception = "ADR-0027-mac-navigation-4.2.0"
    waived = (release_exception is not None and platform in ("win32", "linux", "darwin")
              and complete and report.get("timing_passed") is False
              and report.get("clean_shutdown") is True and "failure_type" not in report)
    report["release_exception"] = release_exception if waived else None
    report["release_accepted"] = report["passed"] or waived
    # The runner is chosen by the workflow, never by a saved verdict. Preserve
    # timing_passed and passed as the result against the physical Mac limits.
    report.pop("hosted_timing", None)
    if hosted_mac and "failure_type" not in report:
        if (platform != "darwin" or not mac_page_policy(product_version)
                or report.get("mac_runner") != "github-hosted"):
            raise ValueError("Hosted timing requires a supported GitHub-hosted Mac report")
        report["hosted_timing"] = hosted_mac_timing(cohorts)
        report["release_accepted"] = (complete and report.get("clean_shutdown") is True
                                      and report["hosted_timing"]["passed"])


def interaction_failure(report):
    lines = ["GUI interaction qualification failed."]
    limits = report.get("timing_limits_us", {})
    for row in report["cohorts"]:
        page = row["kind"] != "refresh" and "page_max" in limits
        metrics = ([("present_elapsed_max_us", "page_max")] if page
                   else [("frame_work_p95_us", "frame_p95")])
        if row["kind"] == "refresh":
            metrics.extend([("frame_work_total_max_us", "refresh_max"),
                            ("present_elapsed_max_us", "refresh_max")])
        else:
            metrics.append(("input_latency_p95_us", "input_p95"))
        failed = [f"{metric}={row[metric] / 1000:.3f} ms (limit {limits[key] / 1000:g} ms)"
                  for metric, key in metrics if metric in row and key in limits and row[metric] > limits[key]]
        if failed:
            loc = f"{row['width']}x{row['height']} {row['mode']} {row['kind']}"
            phases = dict(row.get("phase_p95_us", {}))
            phases.update({key: row[key] for key in ("raster_p95_us", "present_p95_us") if key in row})
            details = ", ".join(f"{key} {value / 1000:.3f} ms" for key, value in phases.items())
            lines.append(f"{loc}: {', '.join(failed)}" + (f". Phase p95: {details}" if details else ""))
    if not report.get("clean_shutdown"):
        lines.append("The application did not shut down cleanly.")
    required = 6 if "window_width" in report else 12
    if len(report["cohorts"]) != required:
        lines.append(f"Completed {len(report['cohorts'])} of {required} required interaction cohorts.")
    return "\n".join(lines)


def require_input_count(metrics, expected):
    actual = metrics.get("input_latency_n")
    if actual != expected:
        raise RuntimeError(f"Expected {expected} input completions, observed {actual}; input was lost or duplicated")


def numeric_observation(snapshot):
    """Keep timing and control identity, never device/process/accessibility text."""
    fields = ("runtime_uptime_ns", "gpu_frame", "gpu_timestamp_ns",
              "gpu_input_timestamp_ns", "gpu_input_latency_ns",
              "input_latency_n", "frame_work_n", "present_n",
              "input_dispatch_latest_us", "input_wait_latest_us",
              "automation_publish_latest_us", "automation_publish_total_max_us",
              "frame_work_latest_us", "present_latest_us", "rebuild_latest_us", "raster_latest_us")
    result = {}
    for key in fields:
        match = re.search(r"\b" + key + r"=(\d+)", snapshot)
        if match:
            result[key] = int(match[1])
    # Use a fixed role vocabulary, since arbitrary strings must not enter the
    # retained diagnostic report even if a provider gives a widget private text.
    roles = {"button", "listitem", "textbox", "checkbox", "radio", "slider",
             "combobox", "table", "row", "cell", "link", "tab", "switch"}
    result["focus"] = [{"id": int(identity), "role": role if role in roles else "other"}
        for identity, role in re.findall(
            r"^\s*widget @w1/main-canvas#(\d+) role=(\w+)[^\n]*\bfocused=true\b",
            snapshot, re.MULTILINE)][:16]
    return result


def decode_snapshot(data, publisher):
    if len(data) > 1024 * 1024:
        raise RuntimeError("Automation snapshot exceeds its bound")
    try:
        value = data.decode("utf-8")
    except UnicodeDecodeError:
        return ""  # The SDK may be replacing a snapshot during this read.
    if not value.endswith("\n") or not re.search(r"\bruntime_uptime_ns=\d+\b", value):
        return ""
    if "ready=true" not in value:
        return ""
    identity = re.search(r"\bpublisher_pid=(\d+)\b", value)
    errors = re.search(r"\bdispatch_errors=(\d+)\b", value)
    if not identity or not errors:
        return ""
    if int(identity[1]) != publisher:
        raise RuntimeError("Automation publisher identity changed")
    if int(errors[1]) != 0 or "error event=" in value:
        raise RuntimeError("Native input dispatch reported an error")
    return value


def windows_helper():
    spec = importlib.util.spec_from_file_location("gui_measure", Path(__file__).with_name("measure-gui-windows.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class Session:
    def __init__(self, binary, home):
        self.binary, self.home = binary, home
        self.ipc = binary.parent / ".zig-cache/native-sdk-automation"
        if self.ipc.exists():
            raise RuntimeError("Use a fresh qualification build directory; existing automation state is not owned")
        self.process = self.job = None
        self.closed = False
        self.sequence = 0
        self.input_trace = []
        self.cohort = {}
        self.win = windows_helper() if sys.platform == "win32" else None

    def start(self):
        if self.win:
            self.win.ensure_no_existing_gui()
            config = self.home / "SD-300"
            env = dict(os.environ, APPDATA=str(self.home), LOCALAPPDATA=str(self.home))
        else:
            config = self.home / ("Library/Application Support/SD-300" if sys.platform == "darwin" else "config/sd300")
            env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.home / "config"), XDG_RUNTIME_DIR=str(self.home / "runtime"))
            (self.home / "runtime").mkdir(mode=0o700)
            self.endpoint = Path(f"/tmp/sd300-{os.geteuid()}/gui.sock") if sys.platform == "darwin" else self.home / "runtime/sd300/gui.sock"
            if self.endpoint.exists():
                raise RuntimeError("Existing GUI session must remain untouched")
        config.mkdir(parents=True)
        (config / "settings.json").write_text(json.dumps({"schema_version": 1, "gui": {
            "audience_mode": "user", "last_section": 0, "tray_enabled": False,
            "close_to_tray": False, "launch_at_login": False, "reduced_motion": True}}), encoding="utf-8")
        if self.win:
            self.job = self.win.Job()
            self.process = self.win.spawn_owned(self.job, [self.binary], env, False)
        else:
            self.process = subprocess.Popen([str(self.binary)], cwd=self.binary.parent, env=env,
                start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.wait(lambda s: "ready=true protocol=7 " in s and f"publisher_pid={self.process.pid} " in s, 30)
        # Snapshots are published on automation work, not on every live tick.
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            state = self.command("profile off")
            if 'name="Overview"' in state:
                return state
            time.sleep(.1)
        raise RuntimeError("GUI did not publish its navigation controls")

    def snapshot(self):
        path = self.ipc / "snapshot.txt"
        try:
            with path.open("rb") as stream:
                before = os.fstat(stream.fileno())
                data = stream.read(1024 * 1024 + 1)
                after = os.fstat(stream.fileno())
        except FileNotFoundError:
            return ""
        if (before.st_size, before.st_mtime_ns) != (after.st_size, after.st_mtime_ns):
            return ""
        return decode_snapshot(data, self.process.pid)

    def wait(self, predicate, seconds=10):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if not psutil.pid_exists(self.process.pid):
                raise RuntimeError("GUI exited during interaction qualification")
            value = self.snapshot()
            if predicate(value):
                return value
            time.sleep(.025)
        raise RuntimeError("Timed out waiting for owned GUI state")

    def command(self, command):
        if "\n" in command or len(command) > 1024:
            raise ValueError("Invalid qualification command")
        prior = self.wait(lambda s: bool(re.search(r"\bruntime_uptime_ns=\d+\b", s)))
        count = int(re.search(r"\bruntime_uptime_ns=(\d+)", prior)[1])
        self.sequence += 1
        target = self.ipc / f"command-{self.sequence}.txt"
        temporary = self.ipc / f"qualification-{self.sequence}.tmp"
        with temporary.open("x", encoding="utf-8", newline="\n") as stream:
            stream.write(command + "\n")
        if target.exists():
            raise RuntimeError("Refusing to replace an existing queued command")
        temporary.rename(target)
        return self.wait(lambda s: not target.exists() and (m := re.search(r"\bruntime_uptime_ns=(\d+)", s)) and int(m[1]) > count)

    def control(self, name):
        role = "listitem" if name in ("Overview", "CPU", "Memory", "Disk", "GPU", "Network", "Processes", "Thermals", "Drivers", "Settings") else "button"
        pattern = r'widget @w1/main-canvas#(\d+) role=(' + role + r') name="' + re.escape(name) + r'"[^\n]*enabled=true[^\n]*actions=\[[^\]\n]*press'
        state = self.wait(lambda s: bool(re.findall(pattern, s)))
        matches = re.findall(pattern, state)
        if len(matches) != 1:
            raise RuntimeError(f"Expected one enabled press control: {name}; found {len(matches)}")
        return matches[0][0]

    def click(self, name):
        return self.input_command(f"widget-click main-canvas {self.control(name)}")

    def input_command(self, command):
        state = self.command("profile on")
        before = numeric_observation(state)
        previous = re.search(r"\binput_latency_n=(\d+)", state)
        prior = int(previous[1]) if previous else 0
        state = self.command(command)
        deadline = time.monotonic() + 5
        while not (measured := re.search(r"\binput_latency_n=(\d+)", state)) or int(measured[1]) <= prior:
            if time.monotonic() >= deadline:
                raise RuntimeError("Input did not reach a responding present")
            time.sleep(.02)
            state = self.command("profile on")
        if len(self.input_trace) >= 256:
            raise RuntimeError("Input diagnostic trace exceeds its bound")
        self.input_trace.append({"sequence": len(self.input_trace) + 1,
            **self.cohort, "kind": "keyboard" if command.startswith("widget-key ") else "click",
            "before": before, "after": numeric_observation(state)})
        return state

    def profile(self):
        self.command("profile off")
        self.command("profile on")

    def metrics(self, require_input=True):
        value = self.command("profile on")
        line = next((line for line in value.splitlines() if line.startswith("frame_profile ")), "")
        result = {key: int(value) for key, value in re.findall(r"(\w+)=(\d+)", line)}
        for stage in (("frame_work", "input_latency") if require_input else ("frame_work",)):
            if result.get(stage + "_n", 0) == 0:
                raise RuntimeError(f"No {stage} measurements were captured")
            if result[stage + "_n"] != result[stage + "_window_n"]:
                raise RuntimeError(f"{stage} percentile window lost sample coverage")
        return result

    def close(self):
        if not self.process:
            return
        try:
            if self.win:
                self.win.clean_quit(self.process)
            else:
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
                    connection.settimeout(2)
                    connection.connect(str(self.endpoint))
                    connection.sendall(b"quit\n")
                if self.process.wait(timeout=15) != 0:
                    raise RuntimeError("GUI did not quit cleanly")
        finally:
            if self.job:
                self.job.close()
            elif self.process.poll() is None:
                os.killpg(self.process.pid, signal.SIGKILL)
                self.process.wait(timeout=5)
            self.process = None
            # This directory was absent before this owned launch. Remove its
            # potentially sensitive snapshots before releasing the temp home.
            if self.ipc.exists() and self.ipc.resolve() == self.binary.parent / ".zig-cache/native-sdk-automation":
                shutil.rmtree(self.ipc)
        self.closed = True


def appkit_timings(report, product_version):
    rows = report["cohorts"]
    report.update(timing_verdict(rows, product_version, "darwin"))
    elapsed_max = max(row["present_elapsed_max_us"] for row in rows if row["kind"] == "refresh")
    report["refresh_elapsed_gate"] = elapsed_max <= report["timing_goals_us"]["refresh_max"]
    report["release_refresh_elapsed_gate"] = elapsed_max <= report["timing_limits_us"]["refresh_max"]
    report["timing_passed"] = report["timing_passed"] and report["release_refresh_elapsed_gate"]
    if not mac_page_policy(product_version):
        return
    # A section switch spans input handling, a background projection and a
    # responding AppKit commit. Its elapsed time includes all three. Only
    # continuous updates are tested against a single display frame.
    limits = report["timing_limits_us"]
    limits["page_max"] = limits["refresh_max"]
    report["timing_policy"] = "mac-page-response"
    report["all_frames_release_gate"] = report["release_frame_gate"]
    report["release_frame_gate"] = all(
        row["frame_work_p95_us"] <= limits["frame_p95"] for row in rows if row["kind"] == "refresh")
    report["release_page_max_gate"] = all(
        row["present_elapsed_max_us"] <= limits["page_max"] for row in rows if row["kind"] != "refresh")
    report["timing_passed"] = all(report[key] for key in (
        "release_frame_gate", "release_input_gate", "release_page_max_gate",
        "release_refresh_gate", "release_refresh_elapsed_gate"))


def mac_samples(row, key, count):
    samples = row.get(key)
    if not isinstance(samples, list) or len(samples) != count:
        raise ValueError(f"Missing Mac {key}")
    work, elapsed = [], []
    for sample in samples:
        if not isinstance(sample, dict):
            raise ValueError(f"Invalid Mac {key} sample")
        frame, latency = sample.get("frame_work_us"), sample.get("elapsed_us")
        # The clocks are read in sequence, as in Qualification.swift.
        if (type(frame) is not int or type(latency) is not int or min(frame, latency) <= 0
                or frame > latency + 25):
            raise ValueError(f"Invalid Mac {key} measurement")
        work.append(frame)
        elapsed.append(latency)
    return work, elapsed


def validate_mac_pages(row, *, standalone):
    """Validate both the input route and the statistics from the individual responses."""
    pointer = row["kind"] == "navigation"
    pages = ["CPU", "Memory", "Disk", "GPU", "Network", "Processes", "Thermals", "Drivers", "Overview"]
    route = pages * 5 if pointer else ["CPU", "Overview"] * 10
    work, elapsed = mac_samples(row, "navigation_samples", len(route))
    # The standalone app tests both sizes in one window. Each hosted window has
    # its own sidebar and starts numbering complete presses and releases at one.
    group = 2 if standalone and row["width"] == 1180 else 0
    if row["mode"] == "Technician mode":
        group += 1
    for i, (sample, page) in enumerate(zip(row["navigation_samples"], route)):
        # The fourth tour starts after the live Processes checks.
        previous = "Processes" if pointer and i == 3 * len(pages) else route[i - 1]
        if sample.get("section") != page or sample.get("previous_section") != previous:
            raise ValueError("Missing or reordered Mac page change")
        if pointer:
            click = sample.get("click_number")
            if type(click) is not int or click != group * len(route) + i + 1:
                raise ValueError("Missing or repeated Mac sidebar click")
    rank = (95 * len(route) + 99) // 100 - 1
    expected = {"input_latency_n": len(route), "frame_work_n": len(route),
                "frame_work_p95_us": sorted(work)[rank], "frame_work_total_max_us": max(work),
                "input_latency_p95_us": sorted(elapsed)[rank], "present_elapsed_max_us": max(elapsed)}
    if any(type(row.get(k)) is not int or row[k] != v for k, v in expected.items()):
        raise ValueError("Inconsistent Mac page measurements")


def validate_mac_refresh(row, work):
    """Check the elapsed maximum as well as drawing time against every live update."""
    frames, elapsed = mac_samples(row, "refresh_samples", len(work))
    if sorted(frames) != work or max(elapsed) != row["present_elapsed_max_us"]:
        raise ValueError("Inconsistent Mac refresh measurements")


def validate_mac_window(report, width, *, standalone=False):
    expected = {(kind, mode) for kind in ("navigation", "keyboard", "refresh")
                for mode in ("User mode", "Technician mode")}
    if ((not standalone and report.get("window_width") != width) or report.get("platform") != "darwin"
            or report.get("automation_enabled") is not True or "failure_type" in report
            or report.get("clean_shutdown") is not True
            or report.get("verified_exports") != ["redacted snapshot", "capabilities"]):
        raise ValueError(f"Incomplete Mac checks for width {width}")
    if mac_page_policy(report["product_version"]):
        if (report.get("rapid_return_verified") is not True
                or not mac_compact_checks(report.get("compact_windows"))):
            raise ValueError(f"Missing compact Processes return check for width {width}")
        startup = report.get("startup")
        if (not isinstance(startup, dict) or type(startup.get("interval_us")) is not int
                or type(startup.get("overview_ready_us")) is not int
                or not 0 < startup["overview_ready_us"] <= startup["interval_us"]
                or startup["interval_us"] < 15_000_000):
            raise ValueError(f"Invalid initial Overview interval for width {width}")
    for row in report["cohorts"]:
        if standalone and row["width"] != width:
            continue
        key = (row["kind"], row["mode"])
        if row["width"] != width or row["height"] != 760 or key not in expected:
            raise ValueError(f"Unexpected or duplicate Mac interaction group at width {width}")
        expected.remove(key)
        if mac_page_policy(report["product_version"]) and not mac_window_fits(row.get("viewport"), width, 760):
            raise ValueError(f"Missing or clipped AppKit window for {key} at {width} × 760")
        if row["kind"] != "refresh" and mac_page_policy(report["product_version"]):
            validate_mac_pages(row, standalone=standalone)
            continue
        n = 18 if row["kind"] == "navigation" else 20
        if standalone and row["kind"] == "refresh":
            n = 10
        if row["frame_work_n"] != n:
            raise ValueError(f"Expected {n} frames for {key} at width {width}")
        if row["kind"] != "refresh":
            require_input_count(row, n)
        else:
            work = sorted(row["frame_work_samples_us"])
            if (len(work) != n or any(type(v) is not int or v <= 0 for v in work)
                    or row["frame_work_p95_us"] != work[(95 * n + 99) // 100 - 1]
                    or row["frame_work_total_max_us"] != work[-1]
                    or type(row["present_elapsed_max_us"]) is not int
                    or row["present_elapsed_max_us"] <= 0):
                raise ValueError(f"Inconsistent refresh samples for {key} at width {width}")
            if mac_page_policy(report["product_version"]):
                validate_mac_refresh(row, work)
    if expected:
        raise ValueError(f"Missing groups for width {width}: {sorted(expected)}")


def combine_mac_windows(compact, wide, product_version, revision, arch, *, hosted_mac=False):
    """Only the combined report can qualify a release. Recheck the raw timings."""
    for width, report in ((950, compact), (1180, wide)):
        validate_mac_window(report, width)
        if hosted_mac and report.get("mac_runner") != "github-hosted":
            raise ValueError(f"Missing hosted Mac identity for width {width}")
        if (report["revision"] != revision or report["product_version"] != product_version
                or report["architecture"] != arch):
            raise ValueError("Mac interaction reports do not match the requested build")
    for key in ("sha256", "engine_sha256", "collector_sha256"):
        if not re.fullmatch("[0-9a-f]{64}", compact[key]) or compact[key] != wide[key]:
            raise ValueError(f"Mismatched Mac binaries: {key}")
    combined = dict(compact, cohorts=compact["cohorts"] + wide["cohorts"])
    del combined["window_width"]
    if mac_page_policy(product_version):
        for field in ("startup", "compact_windows"):
            combined[field] = {str(r["window_width"]): r[field] for r in (compact, wide)}
    appkit_timings(combined, product_version)
    apply_release_acceptance(combined, product_version, "darwin", hosted_mac=hosted_mac)
    return combined


def qualify_appkit(binary, output, report, product_version, width=None, *, hosted_mac=False):
    """Measure actual native controls and a committed responding frame on macOS."""
    endpoint = Path(f"/tmp/sd300-{os.geteuid()}/gui.sock")
    require_idle_endpoint(endpoint)
    report["method"] = ("AppKit input delivery through a responding table and Core Animation commit; "
                        "main-loop active time measures frame work, and elapsed input latency includes waits. Physical scanout excluded.")
    with tempfile.TemporaryDirectory(prefix="sd300-appkit-") as directory:
        evidence = Path(directory) / "interaction.json"
        env = dict(os.environ, HOME=directory)
        env.pop("SD300_QUALIFICATION_WIDTH", None)
        report["architecture"] = os.uname().machine
        if hosted_mac:
            report["mac_runner"] = "github-hosted"
        if width is not None:
            env["SD300_QUALIFICATION_WIDTH"] = str(width)
            report["window_width"] = width
        bundle = Path(directory) / "SD-300 Qualification.app"
        executables = bundle / "Contents/MacOS"
        executables.mkdir(parents=True)
        for name in (binary.name, "sd300", "libsd300_engine.dylib"):
            shutil.copy2(binary.parent / name, executables / name)
        with (bundle / "Contents/Info.plist").open("wb") as info:
            plistlib.dump({
                "CFBundleExecutable": binary.name, "CFBundlePackageType": "APPL",
                "CFBundleIdentifier": "com.qubetx.sd300.qualification",
                "CFBundleName": "SD-300 Qualification", "CFBundleVersion": product_version,
            }, info)
        proc = subprocess.Popen([str(executables / binary.name), "--qualify-interaction", str(evidence)], env=env)
        try:
            ready = Path(directory) / "window-ready"
            deadline = time.monotonic() + 25
            while not ready.exists():
                if proc.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError("The owned AppKit window did not become ready for activation")
                time.sleep(0.05)
            if ready.read_text() != str(proc.pid):
                raise RuntimeError("AppKit window belongs to a different process")
            # The public sd300 gui command opens the bundle with Launch Services.
            # Retain ownership of the executable so crashes and exit status stay observable.
            subprocess.run(["/usr/bin/open", str(bundle)], check=True, timeout=15)
            proc.wait(timeout=70)
            if proc.returncode or not evidence.exists():
                raise RuntimeError(f"Native interaction exited {proc.returncode} without complete evidence")
            result = json.loads(evidence.read_bytes())
            report["cohorts"] = result["cohorts"]
            for field in ("startup", "compact_windows"):
                if field in result:
                    report[field] = result[field]
            if not result.get("complete") or len(report["cohorts"]) != (6 if width else 12):
                raise RuntimeError(result.get("error", "Incomplete native interaction matrix"))
            reports = Path(directory) / "Library/Application Support/SD-300/reports"
            for stem in ("sd300-redacted-snapshot", "sd300-capabilities"):
                files = list(reports.glob(stem + "-*.json"))
                if len(files) != 1 or files[0].is_symlink() or files[0].stat().st_mode & 0o077:
                    raise RuntimeError(f"Missing or non-private {stem} export")
                data = json.loads(files[0].read_bytes())
                if data.get("schema_version") != 2 or data.get("product_version") != product_version:
                    raise RuntimeError(f"Incorrect {stem} schema or version")
                if stem == "sd300-redacted-snapshot":
                    privacy = data["privacy"]
                    if privacy.get("sensitive_values_included") is not False or not privacy.get("redacted_fields"):
                        raise RuntimeError("Exported snapshot lacks its redaction record")
                elif not data.get("capabilities"):
                    raise RuntimeError("Exported capability inventory is empty")
            report["verified_exports"] = ["redacted snapshot", "capabilities"]
            report["clean_shutdown"] = not endpoint.exists()
            report["product_version"] = product_version
            report["rapid_return_verified"] = result.get("rapid_return_verified") is True
            if width is not None:
                validate_mac_window(report, width)
            elif mac_page_policy(product_version):
                for size in (950, 1180):
                    validate_mac_window(report, size, standalone=True)
            appkit_timings(report, product_version)
        except BaseException as error:
            report.update(failure_type=type(error).__name__, failure=str(error))
            raise
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            apply_release_acceptance(report, product_version, sys.platform, hosted_mac=hosted_mac)
            output.parent.mkdir(parents=True,exist_ok=True)
            output.write_text(json.dumps(report,indent=2) + "\n",encoding="utf-8")
    if width is not None:
        print_mac_timing(report)
        if hosted_mac:
            if not report["hosted_timing"]["passed"]:
                raise SystemExit(hosted_mac_failure(report))
        elif not (report["timing_passed"] or (product_version == "4.2.0" and mac_live_limits_met(report))):
            raise SystemExit(interaction_failure(report))
        print(f"Measured width {width}. A release verdict requires both window sizes.")
        return
    if not report["release_accepted"]:
        raise SystemExit(interaction_failure(report))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path, nargs="?")
    parser.add_argument("--hosted-mac", action="store_true",
                        help="Apply ADR 0032 only to paired GitHub-hosted Mac checks")
    parser.add_argument("--mac-width", type=int, choices=(950, 1180), help="Measure one window for a paired Mac check")
    parser.add_argument("--combine-mac", nargs=2, type=Path, metavar=("COMPACT", "WIDE"))
    parser.add_argument("--arch", choices=("arm64", "x86_64"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--inspect", action="store_true", help="Print authored controls only; no timing qualification")
    args = parser.parse_args()
    product_version = tomllib.loads(Path(__file__).resolve().parents[1].joinpath("Cargo.toml").read_text(encoding="utf-8"))["package"]["version"]
    if args.hosted_mac and not mac_page_policy(product_version):
        parser.error("Hosted Mac timing applies to stable versions starting at 4.2.1")
    if args.combine_mac:
        if not args.arch or args.binary or args.mac_width or args.inspect:
            parser.error("--combine-mac requires --arch and two reports only")
        compact, wide = (json.loads(p.read_bytes()) for p in args.combine_mac)
        combined = combine_mac_windows(compact, wide, product_version, args.revision, args.arch,
                                       hosted_mac=args.hosted_mac)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(combined, indent=2) + "\n", encoding="utf-8")
        print_mac_timing(combined)
        if not combined["release_accepted"]:
            if args.hosted_mac and not combined["hosted_timing"]["passed"]:
                raise SystemExit(hosted_mac_failure(combined))
            raise SystemExit(interaction_failure(combined))
        return
    if not args.binary or args.arch or (args.mac_width and (sys.platform != "darwin" or args.inspect)):
        parser.error("Supply a binary. --mac-width only measures Mac interactions.")
    if args.hosted_mac and (not args.mac_width or sys.platform != "darwin"
                            or os.environ.get("GITHUB_ACTIONS") != "true"
                            or os.environ.get("SD300_RUNNER_ENVIRONMENT") != "github-hosted"
                            or os.environ.get("GITHUB_SHA") != args.revision):
        parser.error("--hosted-mac requires a GitHub-hosted Mac, matching revision and one test width")
    binary = args.binary.resolve(strict=True)
    engine = binary.with_name("sd300_engine.dll" if sys.platform == "win32" else "libsd300_engine.dylib" if sys.platform == "darwin" else "libsd300_engine.so")
    collector = binary.with_name("sd300.exe" if sys.platform == "win32" else "sd300")
    report = {"schema": 1, "revision": args.revision, "platform": sys.platform,
        "sha256": hashlib.sha256(binary.read_bytes()).hexdigest(), "automation_enabled": True,
        "engine_sha256": hashlib.sha256(engine.read_bytes()).hexdigest(),
        "collector_sha256": hashlib.sha256(collector.read_bytes()).hexdigest(),
        "method": "Synchronous event work through host present; input receipt to responding present. Queue wait excluded from work. Physical scanout not measured.",
        "cohorts": [], "passed": False}
    if sys.platform == "darwin":
        qualify_appkit(binary, args.output, report, product_version, args.mac_width,
                       hosted_mac=args.hosted_mac)
        return
    session = None
    try:
        with tempfile.TemporaryDirectory(prefix="sd300-interaction-") as directory, ExitStack() as cleanup:
            session = Session(binary, Path(directory))
            cleanup.callback(session.close)
            state = session.start()
            if args.inspect:
                print("\n".join(line for line in state.splitlines() if 'name="CPU"' in line or 'name="Overview"' in line))
                return
            ready_deadline = time.monotonic() + 30
            while 'name="Live"' not in session.command("profile off"):
                if time.monotonic() >= ready_deadline:
                    raise RuntimeError("Monitoring did not become live")
                time.sleep(.25)
            for width, height in ((1180, 760), (950, 760)):
                session.command(f"resize {width} {height}")
                for mode in ("User mode", "Technician mode"):
                    session.cohort = {"width": width, "height": height, "mode": mode, "phase": "mode"}
                    if mode not in session.snapshot():
                        session.click("Technician mode" if mode == "User mode" else "User mode")
                    session.profile()
                    session.cohort["phase"] = "navigation"
                    for _ in range(2):
                        for name in ("CPU", "Memory", "Disk", "GPU", "Network", "Processes", "Thermals", "Drivers", "Settings", "Overview"):
                            session.click(name)
                    data = session.metrics()
                    report["cohorts"].append({"kind": "navigation", "width": width, "height": height, "mode": mode, **data})
                    session.click("Processes")
                    session.profile()
                    session.cohort["phase"] = "keyboard"
                    # Focus traversal exercises repeated keyboard input without
                    # invoking optional diagnostics, exports, repairs or setup.
                    for _ in range(20):
                        session.input_command("widget-key main-canvas tab")
                    report["cohorts"].append({"kind": "keyboard", "width": width, "height": height, "mode": mode, **session.metrics()})
                    require_input_count(report["cohorts"][-1], 20)
                    session.click("Processes")
                    session.profile()
                    # Distinct live refreshes, with no user input. Snapshot
                    # publication itself is outside synchronous frame work.
                    for _ in range(10):
                        time.sleep(1)
                        session.command("profile on")
                    report["cohorts"].append({"kind": "refresh", "width": width, "height": height, "mode": mode, **session.metrics(require_input=False)})
            report.update(timing_verdict(report["cohorts"], product_version, sys.platform))
    except BaseException as error:
        report.update(passed=False, failure_type=type(error).__name__, failure=str(error))
        raise
    finally:
        try:
            if session:
                report["input_trace"] = session.input_trace
                session.close()
                report["clean_shutdown"] = session.closed
            apply_release_acceptance(report, product_version, sys.platform)
        except BaseException as error:
            report.update(passed=False, failure_type=type(error).__name__, failure=str(error))
            raise
        finally:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    if not report.get("release_accepted"):
        raise SystemExit(interaction_failure(report))
    if report.get("release_exception"):
        print("Timing gates FAILED; release accepted only under the operator's "
              f"{report['release_exception']} exception. Measurements and thresholds are unchanged.")


if __name__ == "__main__":
    main()
