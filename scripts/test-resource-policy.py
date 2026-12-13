"""The approved exception changes resource ceilings, never missing/failing evidence."""
import copy
import unittest
from resource_policy import gui_measurement_windows, resource_verdict


class ResourcePolicyTests(unittest.TestCase):
    def test_release_windows_are_short_on_every_platform(self):
        for seconds in (30, 45):
            self.assertEqual(gui_measurement_windows(seconds), [
                ("gui-foreground", "Thermals", False, seconds),
                ("gui-hidden", "Overview", True, seconds)])
        for seconds in (0, 46, 330, 900):
            with self.assertRaises(ValueError):
                gui_measurement_windows(seconds)

    def test_release_margins_and_original_results(self):
        for version in ("4.2.0", "4.2.1", "5.0.0"):
            for hidden in (True, False):
                report = dict(self.report(), cpu_percent_one_core=2 if hidden else 3,
                              rss_mib_max=152, private_mib_max=302, private_gate=False)
                def assess(values):
                    return resource_verdict(values, version, frontend="gui", hidden=hidden, windows=True)
                result = assess(report)
                self.assertTrue(result["passed"])
                self.assertEqual(result["goals"]["cpu_percent_one_core"], 1 if hidden else 2)
                self.assertFalse(result["original_gates"]["cpu_gate"])
                for key in result["limits"]:
                    self.assertFalse(assess({**report, key: report[key] + 0.001})["passed"])
                self.assertFalse(assess({**report, "clean_shutdown": False})["passed"])
        for version in ("4.2.0-rc.1", "4.1.9", "unknown"):
            self.assertFalse(resource_verdict(report, version, frontend="gui")["passed"])

    def report(self):
        return dict(build="release", measured_seconds=45, samples=3000,
                    cpu_percent_one_core=4, rss_mib_max=200, private_mib_max=300,
                    cpu_gate=False, foreground_cpu_gate=False, rss_gate=False,
                    private_gate=True, clean_shutdown=True, terminal_restored=True)

    def assess(self, report, **kwargs):
        return resource_verdict(report, "4.0.0", frontend="gui", **kwargs)

    def test_boundaries_and_original_verdicts_are_preserved(self):
        report = self.report()
        before = copy.deepcopy(report)
        result = self.assess(report, windows=True)
        self.assertTrue(result["passed"])
        self.assertFalse(result["original_gates"]["cpu_gate"])
        self.assertEqual(report, before)
        for key in ("cpu_percent_one_core", "rss_mib_max", "private_mib_max"):
            changed = {**report, key: report[key] + .001}
            self.assertFalse(self.assess(changed, windows=True)["passed"])

    def test_hidden_limit_is_separate(self):
        report = {**self.report(), "cpu_percent_one_core": 3}
        self.assertTrue(self.assess(report, hidden=True)["passed"])
        report["cpu_percent_one_core"] = 3.001
        self.assertFalse(self.assess(report, hidden=True)["passed"])

    def test_authorized_updater_correction_keeps_the_v4_bar(self):
        for version in ("4.0.0", "4.0.1"):
            self.assertTrue(resource_verdict(self.report(), version, frontend="gui")["passed"])
            self.assertFalse(resource_verdict({**self.report(), "clean_shutdown": False}, version, frontend="gui")["passed"])

    def test_exception_expires_for_every_other_version(self):
        for version in ("3.1.3", "4.0.2", "4.1.0", "4.0.0-rc.1", ""):
            self.assertFalse(resource_verdict(self.report(), version, frontend="gui")["passed"])
        report = {**self.report(), "cpu_percent_one_core": 1, "rss_mib_max": 150}
        self.assertTrue(resource_verdict(report, "4.0.2", frontend="gui", hidden=True)["passed"])

    def test_invalid_or_missing_numbers_never_pass(self):
        for key in ("cpu_percent_one_core", "rss_mib_max", "private_mib_max", "measured_seconds"):
            for value in (None, float("nan"), float("inf"), -1, True, "0"):
                self.assertFalse(self.assess({**self.report(), key: value}, windows=True)["passed"])

    def test_functional_failures_and_partial_measurements_still_fail(self):
        for key, value in (("clean_shutdown", False), ("passed", False),
                           ("failure", "cancelled"), ("diagnostic_only", True),
                           ("build", "debug"), ("cpu_gate", None),
                           ("measured_seconds", 44), ("samples", 0)):
            self.assertFalse(self.assess({**self.report(), key: value})["passed"])

    def test_low_cpu_with_missing_workers_fails_qualification(self):
        for windows, prefix in [(True, "sd300:"), (False, "collector:")]:
            report = {**self.report(), "cpu_percent_one_core": 0.85, "rss_mib_max": 12,
                      "diagnostic_live_role_cost": {prefix + "slow": {}}}
            failures = resource_verdict(report, "4.2.0", frontend="tui", windows=windows)["failures"]
            self.assertEqual(failures, ["missing_collector_activity", "missing_collector_connections",
                                        "missing_collector_diagnostics"])

    def test_tui_requires_restored_terminal(self):
        for windows in (True, False):
            report = self.report()
            prefix = "sd300:" if windows else "collector:"
            report["diagnostic_live_role_cost"] = {prefix + topic: {} for topic in
                                                  ("activity", "slow", "connections", "diagnostics")}
            self.assertTrue(resource_verdict(report, "4.0.0", frontend="tui", windows=windows)["passed"])
            report["terminal_restored"] = False
            self.assertFalse(resource_verdict(report, "4.0.0", frontend="tui", windows=windows)["passed"])

    def mac_report(self, total=2.25, hidden=False):
        topics = ["activity", "connections", "slow", "diagnostics"]
        running = (total - 1.125) * 100 / 45
        report = dict(self.report(), rss_mib_max=140, rss_gate=True, footprint_mib_max=55,
                      footprint_unavailable_reads=0, footprint_gate=True, warmup_seconds=15,
                      startup_elapsed=15, startup_cpu_seconds=1.125, launch_window_seconds=45,
                      launch_window_cpu_seconds=1.35, launch_window_cpu_percent=3, launch_window_cpu_gate=False,
                      total_waited_cpu_seconds=total, whole_run_cpu_percent=total * 100 / 60,
                      cpu_percent_one_core=running, cpu_gate=running <= (1 if hidden else 2),
                      diagnostic_live_role_cost={"collector:" + key: {} for key in topics},
                      collector_topics_at_start=topics, collector_topics_at_end=topics)
        for boundary in ("start", "end"):
            report[f"visible_window_count_at_{boundary}"] = 0 if hidden else 1
            report[f"visible_window_sizes_at_{boundary}"] = [] if hidden else [{"width": 650, "height": 420}]
        return report

    def test_mac_cpu_limit_is_for_the_running_interval(self):
        for version in ("4.2.1", "5.0.0"):
            for frontend, hidden in (("gui", False), ("tui", False), ("gui", True)):
                limit = 2 if hidden else 3
                total = 1.125 + 45 * limit / 100
                def assess(data):
                    return resource_verdict(data, version, darwin=True, frontend=frontend, hidden=hidden)
                report = self.mac_report(total, hidden)
                result = assess(report)
                self.assertTrue(result["passed"], result)
                self.assertFalse(result["original_gates"]["launch_window_cpu_gate"])
                self.assertFalse(result["original_gates"]["cpu_gate"])
                self.assertEqual(result["limits"]["cpu_percent_one_core"], limit)
                self.assertEqual(assess(self.mac_report(total + .0001, hidden))["failures"],
                                 ["cpu_percent_one_core"])
                self.assertIn("rss_mib_max", assess(dict(report, rss_mib_max=153, rss_gate=False))["failures"])

    def test_mac_rejects_missing_reversed_or_inconsistent_accounting(self):
        report = self.mac_report()
        for frontend in ("tui", "gui"):
            def assess(data):
                return resource_verdict(data, "4.2.1", frontend=frontend, darwin=True)
            self.assertTrue(assess(report)["passed"])
            for key in ("warmup_seconds", "startup_elapsed", "startup_cpu_seconds", "launch_window_seconds",
                        "launch_window_cpu_seconds", "total_waited_cpu_seconds", "measured_seconds",
                        "launch_window_cpu_percent", "cpu_percent_one_core", "whole_run_cpu_percent",
                        "cpu_gate", "launch_window_cpu_gate"):
                incomplete = report.copy()
                del incomplete[key]
                self.assertFalse(assess(incomplete)["passed"], key)
                for value in (float("nan"), True, "1", .01, report[key] + .1):
                    self.assertIn("incomplete_or_inconsistent_mac_cpu_windows",
                                  assess({**report, key: value})["failures"], (key, value))
            for key, value in (("startup_elapsed", 14.9), ("launch_window_seconds", 44.9),
                               ("launch_window_seconds", 60), ("startup_cpu_seconds", 0),
                               ("launch_window_cpu_seconds", .9), ("total_waited_cpu_seconds", 1.2)):
                self.assertFalse(assess({**report, key: value})["passed"], key)

    def test_mac_terminal_must_keep_working_after_startup(self):
        for field in ("collector_topics_at_start", "collector_topics_at_end"):
            for value in (["slow", "activity", "connections"], "activity connections slow diagnostics", None):
                report = {**self.mac_report(), field: value}
                self.assertEqual(resource_verdict(report, "4.2.1", frontend="tui", darwin=True)["failures"],
                                 ["incomplete_" + field])
                self.assertTrue(resource_verdict(report, "4.2.0", frontend="tui", darwin=True)["passed"])
                self.assertTrue(resource_verdict(report, "4.2.1", frontend="tui")["passed"])

    def test_mac_visible_window_requires_the_monitor_at_both_boundaries(self):
        def assess(report, hidden=False):
            return resource_verdict(report, "4.2.0", frontend="gui", darwin=True, hidden=hidden)
        self.assertTrue(assess(self.mac_report())["passed"])
        self.assertTrue(assess(self.mac_report(total=1.5, hidden=True), True)["passed"])
        self.assertFalse(assess(self.mac_report(), True)["passed"])
        self.assertFalse(assess(self.mac_report(total=1.5, hidden=True))["passed"])
        for boundary in ("start", "end"):
            key = f"visible_window_sizes_at_{boundary}"
            for sizes in (None, [], [None], [{}], [{"width": 129, "height": 151}],
                          [{"width": 649, "height": 788}], [{"width": 1180, "height": 419}]):
                with self.subTest(boundary=boundary, sizes=sizes):
                    result = assess({**self.mac_report(), key: sizes})
                    self.assertEqual(result["failures"], [f"mac_window_at_{boundary}"])
            multiple = self.mac_report()
            multiple[f"visible_window_count_at_{boundary}"] = 2
            multiple[key].insert(0, {"width": 129, "height": 151})
            self.assertTrue(assess(multiple)["passed"])
            multiple[f"visible_window_count_at_{boundary}"] = 0
            self.assertFalse(assess(multiple)["passed"])

    def test_mac_dashboard_and_cpu_must_both_qualify(self):
        for version in ("4.2.1", "5.0.0"):
            def assess(data, hidden=False, frontend="gui"):
                return resource_verdict(data, version, frontend=frontend, darwin=True, hidden=hidden)

            for hidden in (False, True):
                report = self.mac_report(total=1.5, hidden=hidden)
                self.assertTrue(assess(report, hidden)["passed"])
                for boundary in ("start", "end"):
                    with self.subTest(version=version, hidden=hidden, boundary=boundary):
                        count = f"visible_window_count_at_{boundary}"
                        sizes = f"visible_window_sizes_at_{boundary}"
                        for invalid in ({count: None}, {count: True}, {sizes: None},
                                        {sizes: [{"width": 129, "height": 151}]},
                                        {sizes: [{"width": 650, "height": 419}]}):
                            self.assertEqual(assess({**report, **invalid}, hidden)["failures"],
                                             [f"mac_window_at_{boundary}"])
                        broken = {**report, sizes: None, "startup_elapsed": 0}
                        self.assertCountEqual(assess(broken, hidden)["failures"],
                                              ["incomplete_or_inconsistent_mac_cpu_windows",
                                               f"mac_window_at_{boundary}"])
            terminal = {k: v for k, v in report.items() if not k.startswith("visible_window_")}
            self.assertTrue(assess(terminal, frontend="tui")["passed"])

    def test_darwin_release_assessment_requires_complete_physical_footprint(self):
        valid = self.mac_report()
        def assess(value):
            return resource_verdict(value, "4.2.0", frontend="gui", darwin=True)["passed"]
        self.assertTrue(assess(valid))
        self.assertTrue(assess(dict(valid, footprint_mib_max=302, footprint_gate=False)))
        self.assertFalse(assess(dict(valid, footprint_mib_max=302.001, footprint_gate=False)))
        for key, value in (("footprint_mib_max", 301), ("footprint_gate", None),
                           ("footprint_unavailable_reads", 1)):
            self.assertFalse(assess({**valid, key: value}))

    def test_invalid_modes_fail(self):
        with self.assertRaises(ValueError):
            resource_verdict(self.report(), "4.0.0", frontend="tui", hidden=True)
        with self.assertRaises(ValueError):
            resource_verdict(self.report(), "4.0.0", frontend="unknown")


if __name__ == "__main__":
    unittest.main()
