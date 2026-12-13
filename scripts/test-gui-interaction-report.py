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

    def page_window(self, width, version="4.2.1"):
        report = self.window(width)
        report["product_version"] = version
        def viewport(w, h):
            return dict(width=w, height=h, frame_width=w, frame_height=h+28, desktop_width=1280,
                        desktop_height=862, fully_visible=True)

        report["rapid_return_verified"] = True
        report["compact_windows"] = [viewport(650, 420), viewport(650, 392)]
        report["startup"] = dict(overview_ready_us=800_000, interval_us=15_000_000)
        for row in report["cohorts"]:
            row["viewport"] = viewport(width, 760)
            if row["kind"] == "refresh":
                row["refresh_samples"] = [dict(frame_work_us=v, elapsed_us=v + 1000)
                                          for v in row["frame_work_samples_us"]]
                continue
            route = (["CPU", "Memory", "Disk", "GPU", "Network", "Processes", "Thermals", "Drivers", "Overview"] * 5
                     if row["kind"] == "navigation" else ["CPU", "Overview"] * 10)
            values = [dict(previous_section=route[i - 1], section=page,
                           frame_work_us=33000, elapsed_us=52000) for i, page in enumerate(route)]
            if row["kind"] == "navigation":
                offset = 45 if row["mode"] == "Technician mode" else 0
                for i, value in enumerate(values):
                    value["click_number"] = offset + i + 1
                values[27]["previous_section"] = "Processes"
                values[-2]["elapsed_us"] = 91000
            values[-1]["elapsed_us"] = 102000
            row.update(navigation_samples=values, frame_work_n=len(route), input_latency_n=len(route),
                       frame_work_p95_us=33000, frame_work_total_max_us=33000, input_latency_p95_us=52000,
                       present_elapsed_max_us=102000)
        return report

    def hosted(self, first=None, second=None, version="4.2.1"):
        first = first or self.page_window(950, version)
        second = second or self.page_window(1180, version)
        return interaction.combine_mac_windows(
            dict(first, mac_runner="github-hosted"), dict(second, mac_runner="github-hosted"),
            version, "abc", "arm64", hosted_mac=True)

    def set_times(self, window, kind, elapsed, work=None, mode="User mode"):
        row, = [row for row in window["cohorts"] if row["kind"] == kind and row["mode"] == mode]
        count = len(elapsed)
        rank = (95 * count + 99) // 100 - 1
        if work is None:
            work = elapsed
        self.assertEqual(count, len(work))
        samples = row["refresh_samples" if kind == "refresh" else "navigation_samples"]
        self.assertEqual(count, len(samples))
        for sample, frame, delay in zip(samples, work, elapsed):
            sample.update(frame_work_us=frame, elapsed_us=delay)
        row.update(present_elapsed_max_us=max(elapsed), frame_work_total_max_us=max(work),
                   frame_work_p95_us=sorted(work)[rank])
        if kind == "refresh":
            row["frame_work_samples_us"] = work
        else:
            row["input_latency_p95_us"] = sorted(elapsed)[rank]

    def test_hosted_checks_keep_physical_results_and_need_both_windows(self):
        window = self.page_window(950)
        self.set_times(window, "navigation", [250000] + [52000]*36 + [102000]*7 + [250000])
        window.update(mac_runner="github-hosted")
        interaction.appkit_timings(window, "4.2.1")
        interaction.apply_release_acceptance(window, "4.2.1", "darwin", hosted_mac=True)
        self.assertFalse(window["release_accepted"])
        result = self.hosted(window)
        self.assertTrue(result["hosted_timing"]["passed"])
        self.assertEqual(len(result["hosted_timing"]["groups"]), 20)
        self.assertEqual(len(result["hosted_timing"]["previous"]["groups"]), 12)
        self.assertFalse(result["timing_passed"])
        self.assertFalse(result["release_page_max_gate"])
        self.assertTrue(result["release_accepted"])
        self.assertIsNone(result["release_exception"])
        physical = interaction.combine_mac_windows(window, self.page_window(1180), "4.2.1", "abc", "arm64")
        self.assertFalse(physical["release_accepted"])
        self.assertNotIn("hosted_timing", physical)

    def test_hosted_gates_cannot_use_a_saved_pass_or_a_different_runner(self):
        for width in (950, 1180):
            pair = [dict(self.page_window(n), mac_runner="github-hosted") for n in (950, 1180)]
            bad = next(r for r in pair if r["window_width"] == width)
            bad.update(release_accepted=True, hosted_timing={"passed": True})
            self.set_times(bad, "keyboard", [500001] + [52000]*19, mode="Technician mode")
            result = interaction.combine_mac_windows(*pair, "4.2.1", "abc", "arm64", hosted_mac=True)
            self.assertFalse(result["release_accepted"])
            self.assertIn("500.001 ms (limit 500 ms)", interaction.hosted_mac_failure(result))
            del bad["mac_runner"]
            with self.assertRaisesRegex(ValueError, "hosted Mac identity"):
                interaction.combine_mac_windows(*pair, "4.2.1", "abc", "arm64", hosted_mac=True)
        with self.assertRaises(ValueError):
            self.hosted(self.window(950), self.window(1180), "4.2.0")
        self.assertTrue(self.hosted(version="5.0.0")["release_accepted"])

    def test_hosted_isolated_pause_keeps_prior_failure_and_cannot_cross_widths(self):
        first, second = self.page_window(950), self.page_window(1180)
        for window in (first, second):
            self.set_times(window, "keyboard", [500000] + [52000]*19)
        result = self.hosted(first, second)
        self.assertTrue(result["release_accepted"])
        self.assertFalse(result["timing_passed"])
        self.assertFalse(result["hosted_timing"]["previous"]["passed"])
        self.assertIn("250 ms", interaction.hosted_mac_failure(result, previous=True))
        # One more outlier in another mode and method in this window fails.
        self.set_times(first, "refresh", [250001] + [15000]*19, [15000]*20, "Technician mode")
        bad = self.hosted(first, second)
        self.assertFalse(bad["release_accepted"])
        self.assertIn("950 Both modes all action_p99", interaction.hosted_mac_failure(bad))
        self.assertNotIn("1180", interaction.hosted_mac_failure(bad))

    def test_hosted_window_tail_counts_input_and_live_updates_together(self):
        w = self.page_window(950)
        self.set_times(w, "navigation", [102001]*4 + [52000]*41)
        self.set_times(w, "keyboard", [102001]*4 + [52000]*16, mode="Technician mode")
        self.assertTrue(self.hosted(w)["release_accepted"])
        self.set_times(w, "refresh", [102001] + [15000]*19, [15000]*20)
        bad = self.hosted(w)
        self.assertFalse(bad["release_accepted"])
        self.assertIn("elapsed_p95", interaction.hosted_mac_failure(bad))

    def test_hosted_tracks_each_mode_even_when_overall_times_are_good(self):
        for route in ("refresh", "keyboard"):
            with self.subTest(route=route):
                w = self.page_window(1180)
                self.set_times(w, route, [102001]*5 + [52000]*15, [15000]*20)
                bad = self.hosted(second=w)
                self.assertFalse(bad["release_accepted"])
                self.assertIn(f"1180 User mode {route} elapsed_p80", interaction.hosted_mac_failure(bad))

    def test_hosted_input_speed_checks_each_method_and_width(self):
        for kind, count in (("navigation", 45), ("keyboard", 20)):
            with self.subTest(kind=kind):
                w = self.page_window(1180)
                # Spread slow observations across destinations in both modes.
                values = [52001]*(count//5) + [52000]*(count-count//5)
                for mode in ("Technician mode", "User mode"):
                    self.set_times(w, kind, values, mode=mode)
                self.assertTrue(self.hosted(second=w)["release_accepted"])
                values[count//5] += 1
                self.set_times(w, kind, values)
                bad = self.hosted(second=w)
                self.assertFalse(bad["release_accepted"])
                self.assertIn(f"1180 Both modes {kind} input_p80", interaction.hosted_mac_failure(bad))

    def test_hosted_pages_require_a_fast_majority_and_a_limit_in_each_mode(self):
        w = self.page_window(950)
        for count, delay, expected in ((4, 52001, None), (5, 52001, "page_majority"),
                                       (2, 102001, None), (3, 102001, "page_median")):
            with self.subTest(count=count, delay=delay):
                values = ([52000]*5 + [delay] + [52000]*3)*count + [52000]*(45-9*count)
                self.set_times(w, "navigation", values)
                report = self.hosted(w)
                self.assertEqual(report["release_accepted"], expected is None)
                if expected:
                    self.assertIn(expected + " on Processes", interaction.hosted_mac_failure(report))

    def test_hosted_live_drawing_keeps_separate_fast_and_slow_limits(self):
        for count, limit, name in ((8, 18700, "draw_p80"), (2, 52000, "draw_p95")):
            with self.subTest(metric=name):
                w = self.page_window(950)
                self.set_times(w, "refresh", [15000]*20, mode="Technician mode")
                for extra in (0, 1):
                    values = [limit + 1]*(count + extra) + [limit] + [15000]*(19-count-extra)
                    self.set_times(w, "refresh", values)
                    report = self.hosted(w)
                    self.assertEqual(report["release_accepted"], not extra)
                    if extra:
                        self.assertIn(name, interaction.hosted_mac_failure(report))

    def test_hosted_ceiling_checks_work_as_well_as_wall_time(self):
        w = self.page_window(950)
        self.set_times(w, "refresh", [500000] + [15000]*19, [500001] + [15000]*19)
        bad = self.hosted(w)
        self.assertFalse(bad["release_accepted"])
        self.assertIn("maximum", interaction.hosted_mac_failure(bad))

    def test_previous_hosted_input_limits_are_reported_by_route_width_and_mode(self):
        for kind, n in (("navigation", 45), ("keyboard", 20)):
            for count, limit, name in ((n//5, 52000, "input_p80"), (n//20, 102000, "elapsed_p95"),
                                       (0, 250000, "maximum")):
                with self.subTest(kind=kind, limit=limit):
                    wide = self.page_window(1180)
                    values = [limit + 1]*count + [limit] + [52000]*(n-count-1)
                    self.set_times(wide, kind, values, mode="Technician mode")
                    self.assertTrue(self.hosted(second=wide)["hosted_timing"]["previous"]["passed"])
                    values[count] += 1
                    self.set_times(wide, kind, values, mode="Technician mode")
                    bad = self.hosted(second=wide)
                    self.assertFalse(bad["hosted_timing"]["previous"]["passed"])
                    self.assertIn("1180 Technician mode " + kind + " " + name,
                                  interaction.hosted_mac_failure(bad, previous=True))

    def test_previous_slow_page_result_is_retained(self):
        compact = self.page_window(950)
        self.set_times(compact, "navigation", ([52000]*5 + [52001] + [52000]*3)*3 + [52000]*18)
        report = self.hosted(compact)
        self.assertFalse(report["hosted_timing"]["previous"]["passed"])
        self.assertIn("page_median on Processes", interaction.hosted_mac_failure(report, previous=True))

    def test_previous_live_draw_and_full_update_limits_are_retained(self):
        for n, limit, name in ((4, 18700, "draw_p80"), (1, 52000, "draw_p95"),
                               (1, 102000, "elapsed_p95"), (0, 250000, "maximum")):
            with self.subTest(metric=name):
                compact = self.page_window(950)
                samples = [limit+1]*n + [limit] + [15000]*(19-n)
                for passed in (True, False):
                    work = samples if name.startswith("draw") else [15000]*20
                    self.set_times(compact, "refresh", samples, work)
                    result = self.hosted(compact)
                    self.assertEqual(result["hosted_timing"]["previous"]["passed"], passed)
                    if not passed:
                        self.assertIn(name, interaction.hosted_mac_failure(result, previous=True))
                    samples[n] += 1

    def test_hosted_window_rejects_duplicate_or_missing_modes(self):
        rows = self.page_window(950)["cohorts"]
        for incomplete in [rows[:-1], rows[:-1] + [rows[0]]]:
            with self.assertRaisesRegex(ValueError, "Missing or duplicate"):
                interaction.hosted_mac_timing(incomplete)

    def test_hosted_timing_uses_all_samples_in_each_window(self):
        result = self.hosted()
        for width in (950, 1180):
            rows = [r for r in result["hosted_timing"]["groups"] if r["width"] == width]
            self.assertEqual({r["kind"]: r["count"] for r in rows if r["mode"] == "Both modes"},
                             {"navigation": 90, "keyboard": 40, "refresh": 40, "all": 170})
            self.assertEqual([r["mode"] for r in rows].count("User mode"), 3)
            self.assertEqual([r["mode"] for r in rows].count("Technician mode"), 3)

    def test_hosted_timing_never_replaces_complete_functional_evidence(self):
        for change in (lambda r: r.update(rapid_return_verified=False),
                       lambda r: r.update(clean_shutdown=False),
                       lambda r: r.update(verified_exports=[]),
                       lambda r: r["cohorts"][0]["navigation_samples"].pop(),
                       lambda r: r["cohorts"][-1]["refresh_samples"].pop(),
                       lambda r: r["cohorts"][0]["viewport"].update(fully_visible=False),
                       lambda r: r.update(failure_type="lost focus"),
                       lambda r: r.update(engine_sha256="9"*64)):
            compact = self.page_window(950)
            change(compact)
            with self.assertRaises(ValueError):
                self.hosted(compact)

    def test_page_rule_is_per_window_and_mode_and_keeps_original_goals(self):
        for version in ("4.2.1", "4.3.0", "5.0.0"):
            combined = interaction.combine_mac_windows(self.page_window(950, version),
                self.page_window(1180, version), version, "abc", "arm64")
            self.assertTrue(combined["release_accepted"])
            self.assertIsNone(combined["release_exception"])
            self.assertEqual(combined["timing_policy"], "mac-page-response")
            self.assertFalse(combined["frame_gate"] or combined["input_gate"] or combined["all_frames_release_gate"])
            self.assertTrue(combined["release_frame_gate"] and combined["release_page_max_gate"])
        for version in ("4.0.2", "4.2.0", "4.2.1-rc.1", "4.2", "4.2.01"):
            self.assertFalse(interaction.mac_page_policy(version))

    def test_page_rule_rejects_longest_response_and_repeated_slow_input(self):
        for kind in ("navigation", "keyboard"):
            for worst in (False, True):
                with self.subTest(kind=kind, worst=worst):
                    wide = self.page_window(1180)
                    row = next(r for r in wide["cohorts"] if r["kind"] == kind and r["mode"] == "Technician mode")
                    if worst:
                        row["navigation_samples"][-1]["elapsed_us"] = row["present_elapsed_max_us"] = 102001
                    else:
                        row["navigation_samples"][0]["elapsed_us"] = row["input_latency_p95_us"] = 52001
                    combined = interaction.combine_mac_windows(self.page_window(950), wide, "4.2.1", "abc", "arm64")
                    self.assertFalse(combined["release_accepted"])
                    self.assertIn("102.001 ms" if worst else "52.001 ms", interaction.interaction_failure(combined))

    def test_mac_clicks_must_include_both_sides_of_live_monitoring(self):
        for change in (lambda r: r[27].update(previous_section="Overview"),
                       lambda r: r[0].update(previous_section="Processes"),
                       lambda r: r[26].pop("click_number"),
                       lambda r: r[0].update(click_number=True),
                       lambda r: r[29].update(click_number=29),
                       lambda r: r.__delitem__(slice(27, None))):
            compact = self.page_window(950)
            change(compact["cohorts"][0]["navigation_samples"])
            with self.assertRaises(ValueError):
                interaction.combine_mac_windows(compact, self.page_window(1180), "4.2.1", "abc", "arm64")

    def test_mac_click_tail_includes_every_first_visit(self):
        compact = self.page_window(950)
        row = compact["cohorts"][0]
        self.assertEqual(row["input_latency_n"], 45)
        # Two slow responses are inside the tail. The third makes the 43rd
        # ordered click miss the limit, even if it is on the very first page.
        for i in (0, 26, 27, 35):
            bad = self.page_window(950)
            row = bad["cohorts"][0]
            row["navigation_samples"][i]["elapsed_us"] = row["input_latency_p95_us"] = 52001
            result = interaction.combine_mac_windows(bad, self.page_window(1180), "4.2.1", "abc", "arm64")
            self.assertFalse(result["release_accepted"])

    def test_mac_interactions_use_the_actual_content_area_and_visible_desktop(self):
        for version in ("4.2.1", "5.0.0"):
            for width in (950, 1180):
                for i in range(6):
                    for bad in (None, {}, {"width": width - 1}, {"height": 656, "frame_height": 684},
                                {"height": True}, {"frame_height": 684}, {"frame_width": 900},
                                {"desktop_height": 681}, {"desktop_width": width - 1},
                                {"fully_visible": 1}, {"fully_visible": False}):
                        with self.subTest(version=version, width=width, group=i, bad=bad):
                            report = self.page_window(width, version)
                            group = report["cohorts"][i]
                            if bad is None:
                                group.pop("viewport")
                            elif not bad:
                                group["viewport"] = {}
                            else:
                                group["viewport"].update(bad)
                            with self.assertRaisesRegex(ValueError, "AppKit window"):
                                interaction.validate_mac_window(report, width)

    def test_mac_checks_minimum_frame_and_content_separately(self):
        compact, wide = self.page_window(950), self.page_window(1180)
        merged = interaction.combine_mac_windows(compact, wide, "4.2.1", "abc", "arm64")
        self.assertEqual(merged["compact_windows"],
                         {"950": compact["compact_windows"], "1180": wide["compact_windows"]})
        for i in (0, 1):
            for bad in (None, {"width": 640, "frame_width": 640}, {"frame_height": 421},
                        {"desktop_height": 410}, {"fully_visible": False}):
                report = copy.deepcopy(wide)
                if bad is None:
                    report["compact_windows"].pop(i)
                else:
                    report["compact_windows"][i].update(bad)
                with self.assertRaisesRegex(ValueError, "compact Processes"):
                    interaction.combine_mac_windows(compact, report, "4.2.1", "abc", "arm64")
        for change in (lambda d: d.pop("compact_windows"),
                       lambda d: d["compact_windows"].pop("950"),
                       lambda d: d["cohorts"][-1].pop("viewport")):
            changed = copy.deepcopy(merged)
            change(changed)
            interaction.apply_release_acceptance(changed, "4.2.1", "darwin")
            self.assertFalse(changed["release_accepted"])

    def test_local_mac_windows_share_one_click_counter(self):
        local = self.page_window(950)
        local["cohorts"] += self.page_window(1180)["cohorts"]
        for row in local["cohorts"]:
            if row["kind"] == "refresh":
                row["frame_work_n"] = 10
                row["frame_work_samples_us"] = row["frame_work_samples_us"][-10:]
                row["refresh_samples"] = row["refresh_samples"][-10:]
                row["frame_work_p95_us"] = 57000
        interaction.validate_mac_window(local, 950, standalone=True)
        with self.assertRaisesRegex(ValueError, "sidebar click"):
            interaction.validate_mac_window(local, 1180, standalone=True)
        for row in local["cohorts"]:
            if row["width"] == 1180 and row["kind"] == "navigation":
                for sample in row["navigation_samples"]:
                    sample["click_number"] += 90
        interaction.validate_mac_window(local, 1180, standalone=True)

    def test_page_rule_validates_samples_and_rejects_incomplete_controls(self):
        for change in (lambda r: r["navigation_samples"].pop(), lambda r: r.pop("navigation_samples"),
                       lambda r: r.update(frame_work_p95_us=1), lambda r: r.update(input_latency_n=18),
                       lambda r: r["navigation_samples"][-1].update(elapsed_us=120000),
                       lambda r: r["navigation_samples"][0].pop("previous_section"),
                       lambda r: r["navigation_samples"].__setitem__(1, None),
                       lambda r: r["navigation_samples"][1].update(section="CPU"),
                       lambda r: r["navigation_samples"][2].update(frame_work_us=0),
                       lambda r: r["navigation_samples"][3].update(elapsed_us=True)):
            wide = self.page_window(1180)
            change(wide["cohorts"][0])
            with self.assertRaises(ValueError):
                interaction.combine_mac_windows(self.page_window(950), wide, "4.2.1", "abc", "arm64")
        for bad in ({"clean_shutdown": False}, {"verified_exports": []}, {"failure_type": "RuntimeError"},
                    {"rapid_return_verified": False}):
            with self.assertRaises(ValueError):
                interaction.combine_mac_windows(self.page_window(950), dict(self.page_window(1180), **bad),
                                                "4.2.1", "abc", "arm64")

    def test_mac_startup_interval_is_checked_for_each_window(self):
        compact, wide = self.page_window(950), self.page_window(1180)
        wide["startup"]["overview_ready_us"] = 2_000_000
        result = interaction.combine_mac_windows(compact, wide, "4.2.1", "abc", "arm64")
        self.assertEqual(result["startup"], {"950": compact["startup"], "1180": wide["startup"]})
        for bad in (None, {}, dict(overview_ready_us=1, interval_us=14_999_999),
                    dict(overview_ready_us=True, interval_us=15_000_000),
                    dict(overview_ready_us=15_000_001, interval_us=15_000_000)):
            with self.assertRaises(ValueError):
                interaction.combine_mac_windows(compact, dict(wide, startup=bad), "4.2.1", "abc", "arm64")

    def test_combined_report_rechecks_elapsed_refresh_and_drawing_samples(self):
        for change in (lambda row: row.pop("refresh_samples"),
                       lambda row: row["refresh_samples"].pop(),
                       lambda row: row["refresh_samples"][0].update(elapsed_us=True),
                       lambda row: row["refresh_samples"][1].update(elapsed_us=102001),
                       lambda row: row["refresh_samples"][2].update(frame_work_us=12000),
                       lambda row: row["refresh_samples"][3].update(elapsed_us=100),
                       lambda row: row.update(present_elapsed_max_us=57000)):
            wide = self.page_window(1180)
            change(wide["cohorts"][-1])
            with self.assertRaises(ValueError):
                interaction.combine_mac_windows(self.page_window(950), wide, "4.2.1", "abc", "arm64")

    def test_page_rule_keeps_live_drawing_and_stall_limits(self):
        for values in (dict(present_elapsed_max_us=102001),
                       dict(frame_work_total_max_us=102001, frame_work_samples_us=[14000]*19+[102001],
                            present_elapsed_max_us=103001),
                       dict(frame_work_p95_us=18701, frame_work_samples_us=[14000]*18+[18701,57000])):
            wide = self.page_window(1180)
            row = wide["cohorts"][-1]
            row.update(values)
            row["refresh_samples"] = [dict(frame_work_us=v, elapsed_us=v + 1000)
                                      for v in row["frame_work_samples_us"]]
            row["refresh_samples"][-1]["elapsed_us"] = row["present_elapsed_max_us"]
            combined = interaction.combine_mac_windows(self.page_window(950), wide, "4.2.1", "abc", "arm64")
            self.assertFalse(combined["release_accepted"])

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
