"""Measure release TUI resources on native Linux/macOS without a screen observer.

CPU uses wait4's completed process-family accounting, including waited children.
Count shutdown everywhere and report Mac startup separately. RSS/fds are sums
of live descendants every 250 ms from launch.
Requires psutil==7.2.2. Run after builds and interaction observers have finished.
"""
import argparse
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path
import pty
import re
import signal
import struct
import sys
import tempfile
import termios
import threading
import time

import psutil
from resource_policy import MAC_STARTUP_SECONDS, assess_current_build, missing_tui_collectors
from resource_metrics import (FamilyAttribution, descriptor_summary, prepare_mac_cpu, record_cpu,
                              remaining_family, sample_family, sample_mac_launch, start_mac_cpu_window, topics)
from sample_macos import sample_owned_process


class Terminal:
    def __init__(self, binary, env, columns, rows):
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            try:
                fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
                os.execve(binary, [str(binary), "--user"], env)
            except BaseException:
                os._exit(127)
        self.result = None
        self.tail = b""
        self.reader_error = None
        self.reader = threading.Thread(target=self.drain, daemon=True)
        self.reader.start()

    def drain(self):
        pending = b""
        try:
            while chunk := os.read(self.fd, 65536):
                self.tail = (self.tail + chunk)[-16384:]
                pending += chunk
                # Answer terminal setup queries without decoding or inspecting
                # the screen. The retained tail is never exported.
                for match in re.finditer(rb"\x1b\[(?:6n|5n|c|0c)", pending):
                    query = match.group()
                    os.write(self.fd, b"\x1b[1;1R" if query.endswith(b"6n") else b"\x1b[0n" if query.endswith(b"5n") else b"\x1b[?1;2c")
                pending = pending[pending.rfind(b"\x1b"):] if b"\x1b" in pending else b""
                if pending not in (b"\x1b", b"\x1b[", b"\x1b[6", b"\x1b[5", b"\x1b[0"):
                    pending = b""
        except OSError as error:
            if error.errno not in (errno.EIO, errno.EBADF):
                self.reader_error = str(error)

    def poll(self):
        if self.result is None:
            pid, status, usage = os.wait4(self.pid, os.WNOHANG)
            if pid:
                self.result = (os.waitstatus_to_exitcode(status), usage)
        return self.result

    def quit(self):
        os.write(self.fd, b"q")
        deadline = time.monotonic() + 15
        while self.poll() is None and time.monotonic() < deadline:
            time.sleep(.05)
        if self.result is None:
            raise RuntimeError("TUI did not shut down within 15 seconds")
        self.reader.join(timeout=2)
        if self.reader.is_alive() or self.reader_error:
            raise RuntimeError("Terminal pipe did not drain cleanly")
        if self.result[0] != 0 or b"\x1b[?1049l" not in self.tail:
            raise RuntimeError(f"TUI exit/restoration failed: code {self.result[0]}")
        return self.result[1]

    def close(self):
        if self.poll() is None:
            try:
                root = psutil.Process(self.pid)
                children = root.children(recursive=True)
            except psutil.NoSuchProcess:
                children = []
            # Native helpers may own their own process group. Keep their
            # psutil creation-time identity before terminating the ancestor.
            for child in reversed(children):
                try:
                    child.kill()
                except psutil.NoSuchProcess:
                    pass
            try:
                os.killpg(self.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            _, status, usage = os.wait4(self.pid, 0)
            self.result = (os.waitstatus_to_exitcode(status), usage)
        os.close(self.fd)
        self.reader.join(timeout=2)


def main():
    def interrupted(_signal, _frame):
        raise KeyboardInterrupt("Qualification interrupted")
    signal.signal(signal.SIGTERM, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--seconds", type=int, default=45)
    parser.add_argument("--columns", type=int, default=80)
    parser.add_argument("--rows", type=int, default=24)
    parser.add_argument("--enforce-gates", action="store_true")
    parser.add_argument("--profile-cpu", action="store_true", help="macOS stack attribution only; never resource qualification")
    args = parser.parse_args()
    if args.profile_cpu and (sys.platform != "darwin" or args.enforce_gates):
        parser.error("Native stack attribution requires macOS and cannot enforce resource gates")
    if not 5 <= args.seconds <= 60:
        parser.error("Duration must be 5..60 seconds")
    # Short probes and profiling capture startup but cannot qualify a Mac release.
    warmup = MAC_STARTUP_SECONDS if sys.platform == "darwin" and not args.profile_cpu and args.seconds >= 20 else 0
    if warmup + args.seconds > 60 or (sys.platform == "darwin" and args.enforce_gates and not warmup):
        parser.error("Mac CPU checks require 20..45 seconds after 15 seconds of startup")
    binary = args.binary.resolve(strict=True)
    report = {"schema": 2, "binary": str(binary), "sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
              "revision": args.revision, "platform": sys.platform, "build": "release", "dimensions": [args.columns, args.rows],
              "cpu_method": "wait4 user+system including waited descendants; startup and shutdown included; 100% = one logical core",
              "memory_method": "250 ms summed live descendant RSS, conservatively counts shared mappings per process"}
    if warmup:
        prepare_mac_cpu(report)
    elif sys.platform == "darwin":
        report["diagnostic_only"] = True
    terminal = None
    known = {}
    try:
        with tempfile.TemporaryDirectory(prefix="sd300-resource-") as settings:
            env = dict(os.environ, HOME=settings, XDG_CONFIG_HOME=settings, TERM="xterm-256color")
            begin = time.monotonic()
            terminal = Terminal(binary, env, args.columns, args.rows)
            root = psutil.Process(terminal.pid)
            attribution = FamilyAttribution(terminal.pid, measure_mac_footprint=sys.platform == "darwin")
            samples = []
            active_start = begin
            startup_cpu = 0.0
            while time.monotonic() - active_start < args.seconds:
                if terminal.poll() is not None:
                    raise RuntimeError(f"TUI exited during measurement: {terminal.result[0]}")
                samples.append(sample_family(root, known, attribution))
                if warmup:
                    if "startup_elapsed" not in report and time.monotonic() - begin >= warmup:
                        report["collector_topics_at_start"] = sorted(topics(root, binary))
                        startup_cpu, active_start = start_mac_cpu_window(report, root, begin)
                    sample_mac_launch(report, root, begin, args.seconds)
                time.sleep(.25)
            elapsed = time.monotonic() - active_start
            if warmup:
                report["collector_topics_at_end"] = sorted(topics(root, binary))
            if args.profile_cpu:
                report["diagnostic_only"] = True
                report["native_stack_sample"] = sample_owned_process(terminal.pid)
            usage = terminal.quit()
            report["remaining_processes"] = remaining_family(known, attribution)
            if report["remaining_processes"]["count"]:
                raise RuntimeError("Owned process remained after normal shutdown")
            record_cpu(report, usage.ru_utime + usage.ru_stime, elapsed, startup_cpu)
            peak = max(row[0] for row in samples)
            window = max(1, len(samples)//10)
            report.update(measured_seconds=elapsed, samples=len(samples),
                          **attribution.report(),
                          rss_mib_max=peak, rss_gate=peak <= 150,
                          **descriptor_summary(samples), process_count_max=max(row[2] for row in samples),
                          observed_process_identities=len(known), terminal_restored=True, clean_shutdown=True,
                          rss_last_window_delta=sum(r[0] for r in samples[-window:])/window-sum(r[0] for r in samples[:window])/window)
            report["missing_collectors"] = missing_tui_collectors(report)
            if args.profile_cpu:
                report["cpu_gate"] = report["rss_gate"] = None
        if args.enforce_gates:
            assess_current_build(report, frontend="tui", darwin=sys.platform == "darwin", seconds=args.seconds)
    except BaseException as error:
        report.update(passed=False, failure_type=type(error).__name__, failure=str(error))
        raise
    finally:
        if terminal:
            terminal.close()
        for child in known.values():
            try:
                if child.is_running():
                    child.kill()
            except psutil.NoSuchProcess:
                pass
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(report, indent=2))
    if args.enforce_gates and report["missing_collectors"]:
        raise SystemExit("Incomplete TUI workload. Missing collectors: " + ", ".join(report["missing_collectors"]))
    if args.enforce_gates and not report["release_assessment"]["passed"]:
        raise SystemExit("Measured TUI resource gates did not pass")


if __name__ == "__main__":
    main()
