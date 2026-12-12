"""Privacy and identity fixtures for retained native interaction diagnostics."""
import importlib.util
import copy
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("interaction", Path(__file__).with_name("qualify-gui-interaction.py"))
interaction = importlib.util.module_from_spec(spec)
spec.loader.exec_module(interaction)


class NumericObservationTests(unittest.TestCase):
    def test_keeps_input_and_frame_identity_without_private_widget_text(self):
        snapshot = '''ready=true runtime_uptime_ns=8000 publisher_pid=27
  view @w1/main-canvas gpu_frame=14 gpu_timestamp_ns=7900 gpu_input_timestamp_ns=7800 gpu_input_latency_ns=100
    widget @w1/main-canvas#91 role=listitem name="private-device" focused=true enabled=true
    widget @w1/main-canvas#92 role=button name="private-process" focused=false enabled=true
frame_profile input_latency_n=2 frame_work_n=4 present_n=3
'''
        self.assertEqual(interaction.numeric_observation(snapshot), {
            "runtime_uptime_ns": 8000, "gpu_frame": 14, "gpu_timestamp_ns": 7900,
            "gpu_input_timestamp_ns": 7800, "gpu_input_latency_ns": 100,
            "input_latency_n": 2, "frame_work_n": 4, "present_n": 3,
            "focus": [{"id": 91, "role": "listitem"}]})

    def test_bounds_focus_and_does_not_copy_unknown_roles(self):
        snapshot = "\n".join(f'widget @w1/main-canvas#{i} role=private_name name="secret" focused=true' for i in range(30))
        result = interaction.numeric_observation(snapshot)
        self.assertEqual(len(result["focus"]), 16)
        self.assertTrue(all(item["role"] == "other" for item in result["focus"]))
        self.assertNotIn("private", str(result))
        self.assertNotIn("secret", str(result))

    def test_missing_measurements_remain_absent(self):
        self.assertEqual(interaction.numeric_observation(""), {"focus": []})

    def test_latency_splits_are_numeric_and_do_not_replace_end_to_end_latency(self):
        result = interaction.numeric_observation(
            'gpu_input_latency_ns=650000000 input_dispatch_latest_us=3000 '
            'input_wait_latest_us=640000 automation_publish_latest_us=600000 '
            'automation_publish_total_max_us=620000 private_detail="secret"')
        self.assertEqual(result['gpu_input_latency_ns'], 650000000)
        self.assertEqual(result['input_wait_latest_us'], 640000)
        self.assertEqual(result['automation_publish_latest_us'], 600000)
        self.assertNotIn('secret', str(result))


class SnapshotReadTests(unittest.TestCase):
    valid = b"ready=true protocol=7 publisher_pid=27 runtime_uptime_ns=8000 dispatch_errors=0\n"

    def test_partial_snapshot_is_retried_within_the_existing_deadline(self):
        for data in (b"", b"ready=true", self.valid[:-1], b"ready=true\n", self.valid + b"\xc3"):
            self.assertEqual(interaction.decode_snapshot(data, 27), "")
        self.assertEqual(interaction.decode_snapshot(self.valid, 27), self.valid.decode())

    def test_complete_wrong_identity_and_dispatch_errors_still_fail(self):
        with self.assertRaisesRegex(RuntimeError, "identity changed"):
            interaction.decode_snapshot(self.valid, 99)
        with self.assertRaisesRegex(RuntimeError, "dispatch reported"):
            interaction.decode_snapshot(self.valid.replace(b"dispatch_errors=0", b"dispatch_errors=1"), 27)
        with self.assertRaisesRegex(RuntimeError, "exceeds its bound"):
            interaction.decode_snapshot(b"x" * (1024 * 1024 + 1), 27)


class TimingPolicyTests(unittest.TestCase):
    def test_duplicate_or_lost_input_remains_a_functional_failure(self):
        interaction.require_input_count({"input_latency_n": 20}, 20)
        for actual in (None, 0, 19, 21, 38):
            with self.assertRaisesRegex(RuntimeError, "lost or duplicated"):
                interaction.require_input_count({"input_latency_n": actual}, 20)

    def cohorts(self, frame=28000, input_latency=42000, refresh=21000):
        return [{"kind": "navigation", "frame_work_p95_us": frame, "input_latency_p95_us": input_latency},
                {"kind": "refresh", "frame_work_p95_us": 12000, "frame_work_total_max_us": refresh}]

    def test_operator_policy_applies_to_all_three_operating_systems(self):
        for platform in ("win32", "linux", "darwin"):
            result = interaction.timing_verdict(self.cohorts(), "4.0.0", platform)
            self.assertTrue(result["timing_passed"])
            self.assertFalse(result["frame_gate"])
            self.assertTrue(result["input_gate"])
            self.assertEqual(result["timing_limits_us"]["frame_p95"], 100000)

    def test_future_versions_and_unknown_platforms_keep_original_limits(self):
        for version, platform in (("4.0.2", "darwin"), ("4.1.0", "win32"), ("4.0.0-rc.1", "linux"), ("4.0.0", "unknown")):
            result = interaction.timing_verdict(self.cohorts(), version, platform)
            self.assertFalse(result["timing_passed"])
            self.assertEqual(result["timing_policy"], "original-targets")

    def test_authorized_updater_correction_keeps_the_same_bounded_policy(self):
        for platform in ("win32", "linux", "darwin"):
            self.assertTrue(interaction.timing_verdict(self.cohorts(), "4.0.1", platform)["timing_passed"])
            self.assertFalse(interaction.timing_verdict(self.cohorts(input_latency=100001), "4.0.1", platform)["timing_passed"])

    def test_each_release_limit_remains_enforced(self):
        for cohorts in (self.cohorts(frame=100001), self.cohorts(input_latency=100001), self.cohorts(refresh=100001)):
            self.assertFalse(interaction.timing_verdict(cohorts, "4.0.0", "darwin")["timing_passed"])
        self.assertTrue(interaction.timing_verdict(self.cohorts(frame=100000, input_latency=100000, refresh=100000), "4.0.0", "darwin")["timing_passed"])

    def test_release_margin_preserves_original_goals(self):
        for version in ("4.2.0", "4.2.1", "5.0.0"):
            for platform in ("linux", "win32", "darwin"):
                result = interaction.timing_verdict(self.cohorts(18700, 52000, 102000), version, platform)
                self.assertTrue(result["timing_passed"])
                self.assertFalse(result["frame_gate"] or result["input_gate"] or result["refresh_stall_gate"])
                for rows in (self.cohorts(18701), self.cohorts(17000, 52001), self.cohorts(17000, 51000, 102001)):
                    self.assertFalse(interaction.timing_verdict(rows, version, platform)["timing_passed"])
        for version, platform in (("4.2.0-rc.1", "darwin"), ("4.2.0", "unknown")):
            self.assertFalse(interaction.timing_verdict(self.cohorts(17113), version, platform)["timing_passed"])

    def test_missing_measurements_do_not_pass(self):
        for cohorts in ([], self.cohorts()[:1], self.cohorts()[1:]):
            self.assertFalse(interaction.timing_verdict(cohorts, "4.0.0", "linux")["timing_passed"])
        with self.assertRaises(KeyError):
            interaction.timing_verdict([{"kind": "navigation"}], "4.0.0", "linux")


class ReleaseAcceptanceTests(unittest.TestCase):
    def window(self, width):
        report = dict(platform="darwin", architecture="arm64", revision="abc", product_version="4.2.0",
                      window_width=width, automation_enabled=True, clean_shutdown=True, cohorts=[],
                      sha256="a"*64, engine_sha256="e"*64, collector_sha256="c"*64,
                      verified_exports=["redacted snapshot", "capabilities"])
        for row in self.report()["cohorts"]:
            if row["width"] != width:
                continue
            n = 18 if row["kind"] == "navigation" else 20
            row.update(frame_work_n=n, frame_work_p95_us=14000, frame_work_total_max_us=57000,
                       present_elapsed_max_us=58000)
            if row["kind"] == "refresh":
                row["frame_work_samples_us"] = [14000]*19 + [57000]
            else:
                row.update(input_latency_n=n, input_latency_p95_us=15000)
            report["cohorts"].append(row)
        interaction.appkit_timings(report, "4.2.0")
        interaction.apply_release_acceptance(report, "4.2.0", "darwin")
        self.assertFalse(report["release_accepted"])
        return report

    def test_both_windows_require_matching_binaries_and_complete_evidence(self):
        def paired(wide):
            return interaction.combine_mac_windows(self.window(950), wide, "4.2.0", "abc", "arm64")
        report = paired(self.window(1180))
        self.assertTrue(report["passed"])
        self.assertEqual(len(report["cohorts"]), 12)
        for key, value in (("window_width", 950), ("architecture", "x86_64"), ("revision", "def"),
                           ("verified_exports", []), ("product_version", "4.2.1"), ("clean_shutdown", False),
                           ("sha256", "b"*64), ("collector_sha256", ""), ("engine_sha256", "d"*64)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                paired(dict(self.window(1180), **{key: value}))
        for change in (lambda rows: rows.pop(), lambda rows: rows.append(rows[0]),
                       lambda rows: rows[-1]["frame_work_samples_us"].pop(),
                       lambda rows: rows[-1].update(frame_work_n=19),
                       lambda rows: rows[-1].update(frame_work_p95_us=100)):
            wide = self.window(1180)
            change(wide["cohorts"])
            with self.assertRaises(ValueError):
                paired(wide)

    def test_combined_verdict_checks_outliers_and_ignores_claimed_passes(self):
        for values in (dict(present_elapsed_max_us=102001),
                       dict(frame_work_total_max_us=102001, frame_work_samples_us=[14000]*19+[102001]),
                       dict(frame_work_p95_us=18701, frame_work_samples_us=[14000]*18+[18701,57000])):
            wide = self.window(1180)
            wide["cohorts"][-1].update(values)
            wide["release_accepted"] = True
            combined = interaction.combine_mac_windows(self.window(950), wide, "4.2.0", "abc", "arm64")
            self.assertFalse(combined["release_accepted"])

    def report(self):
        return {"timing_passed": False, "clean_shutdown": True, "frame_gate": False,
                "cohorts": [{"kind": kind, "width": width, "height": 760, "mode": mode}
                            for kind in ("navigation", "keyboard", "refresh")
                            for width in (1180, 950)
                            for mode in ("User mode", "Technician mode")]}

    def test_incomplete_matrix_cannot_pass_even_with_green_timings(self):
        report = self.report()
        report["timing_passed"] = True
        report["cohorts"].pop()
        interaction.apply_release_acceptance(report, "4.2.0", "linux")
        self.assertFalse(report["release_accepted"])
        self.assertIn("11 of 12", interaction.interaction_failure(report))

    def test_error_names_failed_cohort_measurement_limit_and_phase(self):
        report = self.report()
        report["timing_limits_us"] = {"frame_p95": 16700, "input_p95": 50000, "refresh_max": 100000}
        report["cohorts"][0].update(frame_work_p95_us=24000, input_latency_p95_us=37000,
                                    phase_p95_us={"raster": 22000})
        message = interaction.interaction_failure(report)
        self.assertIn("1180x760 User mode navigation", message)
        self.assertIn("24.000 ms (limit 16.7 ms)", message)
        self.assertIn("raster 22.000 ms", message)
        self.assertNotIn("input_latency_p95_us", message)

    def test_eula_exception_preserves_failed_verdicts_and_measurements(self):
        for platform in ("win32", "linux", "darwin"):
            report = self.report()
            original = copy.deepcopy(report)
            interaction.apply_release_acceptance(report, "4.0.2", platform)
            self.assertTrue(report["release_accepted"])
            self.assertFalse(report["passed"])
            self.assertEqual(report["release_exception"], "ADR-0021-eula-4.0.2")
            for key, value in original.items():
                self.assertEqual(report[key], value)

    def test_exception_never_covers_functional_failure_or_missing_evidence(self):
        cases = []
        for key, value in (("failure_type", "RuntimeError"), ("clean_shutdown", False),
                           ("timing_passed", None)):
            report = self.report()
            report[key] = value
            cases.append(report)
        report = self.report()
        report["cohorts"].pop()
        cases.append(report)
        report = self.report()
        report["cohorts"][-1] = report["cohorts"][0]
        cases.append(report)
        for version in ("4.0.2", "4.1.0"):
            for case in cases:
                report = copy.deepcopy(case)
                interaction.apply_release_acceptance(report, version, "win32")
                self.assertFalse(report["release_accepted"])
                self.assertIsNone(report["release_exception"])

    def test_overview_exception_retains_failed_original_targets(self):
        for platform in ("win32", "linux", "darwin"):
            report = self.report()
            report.update(interaction.timing_verdict(TimingPolicyTests().cohorts(), "4.1.0", platform))
            original = copy.deepcopy(report)
            interaction.apply_release_acceptance(report, "4.1.0", platform)
            self.assertTrue(report["release_accepted"])
            self.assertFalse(report["passed"])
            self.assertEqual(report["release_exception"], "ADR-0025-overview-4.1.0")
            self.assertEqual(report["timing_limits_us"], {"frame_p95": 16700, "input_p95": 50000, "refresh_max": 100000})
            for key, value in original.items():
                self.assertEqual(report[key], value)

    def test_mac_navigation_release_decision(self):
        base = self.report()
        base.update(release_refresh_elapsed_gate=True, verified_exports=["redacted snapshot", "capabilities"])
        for row in base["cohorts"]:
            row.update(frame_work_p95_us={"navigation": 300000, "keyboard": 17113, "refresh": 14000}[row["kind"]])
            if row["kind"] == "refresh":
                row["frame_work_total_max_us"] = 26000
            else:
                row["input_latency_p95_us"] = 310000 if row["kind"] == "navigation" else 20000
        base.update(interaction.timing_verdict(base["cohorts"], "4.2.0", "darwin"))
        def assess(report, version="4.2.0", platform="darwin"):
            interaction.apply_release_acceptance(report, version, platform)
            self.assertFalse(report["passed"])
            return report["release_accepted"]
        self.assertTrue(assess(copy.deepcopy(base)))
        for version, platform in (("4.2.1", "darwin"), ("4.2.0-rc.1", "darwin"),
                                  ("4.2.0", "win32"), ("4.2.0", "linux")):
            self.assertFalse(assess(copy.deepcopy(base), version, platform))
        for key, value in (("verified_exports", []), ("release_refresh_elapsed_gate", False),
                           ("release_refresh_gate", False),
                           ("clean_shutdown", False), ("failure_type", "RuntimeError")):
            self.assertFalse(assess(dict(copy.deepcopy(base), **{key: value})))
        for kind, metric, value in (("keyboard", "input_latency_p95_us", 52001),
                                    ("refresh", "frame_work_p95_us", 18701),
                                    ("refresh", "frame_work_total_max_us", 102001)):
            report = copy.deepcopy(base)
            next(row for row in report["cohorts"] if row["kind"] == kind)[metric] = value
            report.update(interaction.timing_verdict(report["cohorts"], "4.2.0", "darwin"))
            self.assertFalse(assess(report))

    def test_other_versions_and_platforms_still_fail(self):
        for version, platform in (("4.0.1", "darwin"), ("4.0.3", "win32"),
                                  ("4.1.1", "linux"), ("4.0.2-rc.1", "linux"),
                                  ("4.1.0-rc.1", "darwin"), ("4.2.0", "win32"),
                                  ("4.0.2", "unknown"), ("4.1.0", "unknown")):
            report = self.report()
            interaction.apply_release_acceptance(report, version, platform)
            self.assertFalse(report["release_accepted"])


if __name__ == "__main__":
    unittest.main()
