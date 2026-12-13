import unittest
from unittest.mock import patch
import runpy
import ctypes as c
import os
import sys
import subprocess
import threading
import time
from pathlib import Path
from types import SimpleNamespace
import psutil
from resource_metrics import sample_family, descriptor_summary, FamilyAttribution, linux_mapping_totals, remaining_family
from sample_macos import ThreadInfo, native_thread_counters, sampled_thread_ids, thread_counters, thread_delta


class Process:
    pid = 42
    def __init__(self, denied=False):
        self.denied = denied
    def create_time(self):
        return 100
    def children(self, recursive):
        return []
    def memory_info(self):
        return SimpleNamespace(rss=1024 * 1024)
    def num_fds(self):
        if self.denied:
            raise psutil.AccessDenied(self.pid)
        return 0
    def cpu_times(self):
        return SimpleNamespace(user=.2, system=.1)
    def cmdline(self):
        return ["/private/path/sd300", "collect-server", "slow"]


class Metrics(unittest.TestCase):
    def test_window_probe_keeps_bounds_on_failure_and_respects_legacy_and_linux(self):
        check = runpy.run_path(str(Path(__file__).with_name("measure-gui-unix.py")))["check_visibility"]

        def small_window(pid, bounds):
            self.assertEqual(pid, 42)
            bounds.append({"width": 129, "height": 151})
            return 1

        report = {"mode": "foreground"}
        with patch.dict(check.__globals__, visible_windows=small_window):
            with patch.object(sys, "platform", "darwin"):
                with self.assertRaisesRegex(RuntimeError, "At start.*650.*420.*129.*151"):
                    check(42, report, "start", hidden=False, legacy=False)
                self.assertEqual(report["visible_window_count_at_start"], 1)
                self.assertEqual(report["visible_window_sizes_at_start"], [{"width": 129, "height": 151}])
                check(42, report, "end", hidden=False, legacy=True)
            with patch.object(sys, "platform", "linux"):
                report = {"mode": "foreground"}
                check(42, report, "start", hidden=False, legacy=False)
                self.assertNotIn("visible_window_sizes_at_start", report)
                with self.assertRaisesRegex(RuntimeError, "At end"):
                    check(42, {"mode": "hidden"}, "end", hidden=True, legacy=False)

    def test_native_thread_ids_and_nanosecond_counter_contract(self):
        self.assertEqual(c.sizeof(ThreadInfo), 112)
        self.assertEqual(sampled_thread_ids("    4281 Thread_68724: main\n 2 Thread_91\n 3 Thread_91\n junk Thread_12"), [91, 68724])
        with self.assertRaises(RuntimeError):
            sampled_thread_ids("\n".join(f"1 Thread_{i}" for i in range(1, 1026)))
        def query(pid, flavor, identity, buffer, size):
            self.assertEqual((pid, flavor, size), (42, 15, 112))
            info = c.cast(buffer, c.POINTER(ThreadInfo)).contents
            info.user_ns, info.system_ns = 250000000, 500000000
            return size if identity == 9 else size - 1
        self.assertEqual(native_thread_counters(42, [9, 10], query), {9: .75})
        self.assertIsNone(native_thread_counters(42, [10], query))
        self.assertIsNone(native_thread_counters(42, [], query))

    @unittest.skipUnless(sys.platform == "darwin", "requires the native libproc ABI")
    def test_native_thread_cpu_matches_independent_current_thread_clock(self):
        identity = threading.get_native_id()
        before = native_thread_counters(os.getpid(), [identity])
        self.assertIsNotNone(before, "Own thread must be readable without task_for_pid")
        cpu_begin = time.thread_time()
        deadline = time.monotonic() + .15
        while time.monotonic() < deadline:
            pass
        expected = time.thread_time() - cpu_begin
        after = native_thread_counters(os.getpid(), [identity])
        self.assertIsNotNone(after)
        self.assertAlmostEqual(after[identity] - before[identity], expected, delta=.02)

    def test_thread_cpu_attributes_work_without_counting_waiting_stack_frequency(self):
        result = thread_delta({1: 8, 2: 1, 3: 9, 4: 1}, {1: 8, 2: 1.1, 3: 0, 5: .5}, 5)
        self.assertTrue(result["available"])
        self.assertEqual([row["thread_id"] for row in result["threads"]], [2, 1])
        self.assertAlmostEqual(result["threads"][0]["cpu_percent_one_core"], 2)
        self.assertEqual(result["threads"][1]["cpu_seconds"], 0)
        self.assertEqual((result["new_threads"], result["ended_threads"], result["reset_counters"]), (1, 1, 1))
        self.assertFalse(thread_delta(None, {}, 5)["available"])
        self.assertFalse(thread_delta({}, {}, 0)["available"])
        bounded = thread_delta({i: 0 for i in range(40)}, {i: 1 for i in range(40)}, 5)
        self.assertEqual(len(bounded["threads"]), 32)
        self.assertTrue(bounded["truncated"])

    def test_thread_counter_denial_and_invalid_values_remain_unavailable(self):
        def denied():
            raise psutil.AccessDenied(42)
        self.assertIsNone(thread_counters(SimpleNamespace(threads=denied)))
        self.assertIsNone(thread_counters(SimpleNamespace(threads=lambda: [SimpleNamespace(id=1, user_time=float("nan"), system_time=0)])))
        counters = thread_counters(SimpleNamespace(threads=lambda: [SimpleNamespace(id=9, user_time=.25, system_time=.5)]))
        self.assertEqual(counters, {9: .75})

    def test_mac_monitor_and_terminal_share_one_session_and_clock(self):
        from resource_metrics import prepare_mac_cpu, start_mac_cpu_window, sample_mac_launch, record_cpu
        for script in ("measure-gui-unix.py", "measure-tui-unix.py"):
            if script == "measure-tui-unix.py" and os.name == "nt":
                continue
            module = runpy.run_path(str(Path(__file__).with_name(script)))
            for function in (prepare_mac_cpu, start_mac_cpu_window, sample_mac_launch, record_cpu):
                self.assertIs(module[function.__name__], function)
        report = {}
        prepare_mac_cpu(report)
        root = object()
        with patch("resource_metrics.time.monotonic", side_effect=[115, 130, 145, 145]), \
                patch("resource_metrics.mac_family_cpu_seconds", side_effect=[1.5, 1.8]) as read:
            cpu, start = start_mac_cpu_window(report, root, 100)
            self.assertEqual((cpu, start, report["startup_elapsed"]), (1.5, 115, 15))
            sample_mac_launch(report, root, 100, 45)
            self.assertNotIn("launch_window_seconds", report)
            sample_mac_launch(report, root, 100, 45)
            sample_mac_launch(report, root, 100, 45)
            self.assertEqual(read.call_count, 2)
        record_cpu(report, 2.4, 45, cpu)
        self.assertEqual(report["launch_window_cpu_seconds"], 1.8)
        self.assertEqual(report["launch_window_seconds"], 45)
        self.assertEqual(report["launch_window_cpu_percent"], 4)
        self.assertAlmostEqual(report["cpu_percent_one_core"], 2)
        self.assertEqual(report["whole_run_cpu_percent"], 4)
        self.assertTrue(report["cpu_gate"])
        self.assertFalse(report["launch_window_cpu_gate"])

    def test_mac_counters_must_be_present_in_order(self):
        from resource_metrics import start_mac_cpu_window, sample_mac_launch, record_cpu
        report = {"warmup_seconds": 15}
        with self.assertRaises(RuntimeError):
            record_cpu(report, 2, 45)
        with patch("resource_metrics.time.monotonic", return_value=15), \
                patch("resource_metrics.mac_family_cpu_seconds", return_value=1):
            with self.assertRaises(RuntimeError):
                start_mac_cpu_window(report, None, 1)
            start_mac_cpu_window(report, None, 0)
            with self.assertRaises(RuntimeError):
                start_mac_cpu_window(report, None, 0)
        with patch("resource_metrics.time.monotonic", return_value=45), \
                patch("resource_metrics.mac_family_cpu_seconds", return_value=.9):
            with self.assertRaises(RuntimeError):
                sample_mac_launch(report, None, 0, 45)

    def test_mac_launch_and_running_cpu_are_both_retained(self):
        record = runpy.run_path(str(Path(__file__).with_name("measure-gui-unix.py")))["record_cpu"]
        report = dict(mode="foreground", startup_elapsed=15, launch_window_cpu_percent=4.0)
        record(report, 2.4, 45, 1.5)
        self.assertAlmostEqual(report["cpu_percent_one_core"], 2)
        self.assertAlmostEqual(report["whole_run_cpu_percent"], 4)
        self.assertFalse(report["launch_window_cpu_gate"])
        self.assertTrue(report["cpu_gate"])
        with self.assertRaises(RuntimeError):
            record(report, 1, 45, 1.5)
        with self.assertRaises(RuntimeError):
            record(dict(mode="hidden", startup_elapsed=15), 2, 45, 1)
        cold = dict(mode="hidden")
        record(cold, 1, 45)
        self.assertFalse(cold["cpu_gate"])
        self.assertAlmostEqual(cold["cpu_percent_one_core"], 100 / 45)
        self.assertNotIn("launch_window_cpu_gate", cold)

    @unittest.skipUnless(sys.platform == "darwin", "Darwin process accounting")
    def test_mac_clock_includes_waited_helper_in_native_time_units(self):
        from resource_metrics import mac_family_cpu_seconds
        # Block on stdin after the helper has exited so the count is stable.
        helper = "sum(i*i for i in range(2000000))"
        program = ("import subprocess, sys; "
                   f"subprocess.check_call([sys.executable, '-c', {helper!r}]); "
                   "print('ready', flush=True); input()")
        with subprocess.Popen([sys.executable, "-c", program], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as child:
            try:
                self.assertEqual(child.stdout.readline(), b"ready\n")
                root = psutil.Process(child.pid)
                direct = root.cpu_times()
                start = mac_family_cpu_seconds(root)
                self.assertGreater(start, direct.user + direct.system)
                child.stdin.write(b"\n")
                child.stdin.flush()
                _, status, usage = os.wait4(child.pid, 0)
                child.returncode = os.waitstatus_to_exitcode(status)
                self.assertEqual(child.returncode, 0)
                total = usage.ru_utime + usage.ru_stime
                self.assertLessEqual(start, total)
                self.assertGreater(start, total * 0.5)
            finally:
                if child.returncode is None:
                    child.kill()

    def test_completed_window_metrics_survive_a_later_shutdown_failure(self):
        record = runpy.run_path(str(Path(__file__).with_name("measure-gui-unix.py")))["record_window"]
        report = {}
        record(report, [(10, 4, 1), (12, None, 2)], 330, {(42, 100): Process()}, FamilyAttribution(42))
        self.assertEqual(report["measured_seconds"], 330)
        self.assertEqual(report["rss_mib_max"], 12)
        self.assertEqual(report["process_count_max"], 2)
        self.assertIsNone(report["fd_count_max"])
        self.assertEqual(report["rss_last_window_delta"], 2)
        self.assertNotIn("clean_shutdown", report)
        self.assertNotIn("cpu_percent_one_core", report)  # Requires final wait4 accounting.

    def test_shutdown_evidence_distinguishes_zombies_without_private_paths(self):
        child = Process()
        child.is_running = lambda: True
        child.status = lambda: psutil.STATUS_ZOMBIE
        child.ppid = lambda: 1
        attribution = FamilyAttribution(1)
        known = {}
        sample_family(child, known, attribution)
        report = remaining_family(known, attribution)
        self.assertEqual(report["count"], 1)
        self.assertEqual(report["processes"][0]["state"], "zombie")
        self.assertEqual(report["processes"][0]["role"], "collector:slow")
        self.assertNotIn("private", str(report))

    def test_collector_presence_does_not_inspect_protected_helper_executables(self):
        topics = runpy.run_path(str(Path(__file__).with_name("measure-gui-unix.py")))["topics"]
        def denied():
            raise psutil.AccessDenied(44)
        cli = Path("sd300").resolve()
        helper = SimpleNamespace(cmdline=lambda: ["ping", "example.invalid"], exe=denied)
        worker = SimpleNamespace(cmdline=lambda: [str(cli), "collect-server", "slow"], exe=lambda: str(cli))
        unreadable = SimpleNamespace(cmdline=denied)
        root = SimpleNamespace(children=lambda recursive: [helper, worker, unreadable])
        self.assertEqual(topics(root, cli), {"slow"})
        root.children = lambda recursive: [helper, unreadable]
        self.assertEqual(topics(root, cli), set())

    def test_mapping_units_and_redaction(self):
        report = linux_mapping_totals("""1000-2000 r-xp 000000 00:00 0 /private/user/libLLVM.so
Rss: 2048 kB
2000-3000 rw-p 000000 00:00 0
Rss: 1024 kB
3000-4000 r-xp 000000 00:00 0 /private/user/sd300-gui
Rss: 512 kB
""")
        self.assertEqual(report, {"graphics_libraries": 2, "anonymous": 1, "product_files": .5})
        self.assertNotIn("private", str(report))
        with self.assertRaises(ValueError):
            linux_mapping_totals("")
        with self.assertRaises(ValueError):
            linux_mapping_totals("Rss: 12 bytes")

    def test_descriptor_denial_preserves_memory_and_process_identity(self):
        known = {}
        sample = sample_family(Process(denied=True), known)
        self.assertEqual(sample, (1, None, 1))
        self.assertIn((42, 100), known)
        summary = descriptor_summary([sample, (1, 9, 1)])
        self.assertIsNone(summary["fd_count_max"])
        self.assertEqual(summary["observed_fd_count_max"], 9)
        self.assertEqual(summary["fd_unavailable_samples"], 1)

    def test_measured_zero_descriptors_remains_zero(self):
        summary = descriptor_summary([sample_family(Process(), {})])
        self.assertEqual(summary["fd_count_max"], 0)
        self.assertEqual(summary["fd_unavailable_samples"], 0)

    def test_attribution_counts_each_identity_once_and_reports_only_fixed_roles(self):
        attribution = FamilyAttribution(1)
        sample_family(Process(), {}, attribution)
        sample_family(Process(), {}, attribution)
        report = attribution.report()
        role = report["diagnostic_live_role_cost"]["collector:slow"]
        self.assertAlmostEqual(role["observed_cpu_seconds"], .3)
        self.assertEqual(report["rss_peak_roles"]["collector:slow"]["rss_mib"], 1)
        self.assertNotIn("private", str(report))
        reused = Process()
        reused.create_time = lambda: 101
        sample_family(reused, {}, attribution)
        self.assertAlmostEqual(attribution.report()["diagnostic_live_role_cost"]["collector:slow"]["observed_cpu_seconds"], .6)


if __name__ == "__main__":
    unittest.main()
