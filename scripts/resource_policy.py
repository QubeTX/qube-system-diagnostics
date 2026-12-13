"""Assess resource reports without changing their original measurements/verdicts."""
import math
import re
from pathlib import Path


def release_margin_enabled(version):
    """Apply the standing allowance to stable releases starting with 4.2.0."""
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:[.](?:0|[1-9][0-9]*)){2}", version):
        return False
    return tuple(map(int, version.split("."))) >= (4, 2, 0)


def assess_current_build(report, **options):
    """Use the same limits for standalone --enforce-gates and matrix qualification."""
    import tomllib

    manifest = Path(__file__).resolve().parents[1] / "Cargo.toml"
    version = tomllib.loads(manifest.read_text(encoding="utf-8"))["package"]["version"]
    report["release_assessment"] = resource_verdict(report, version, **options)


def gui_measurement_windows(seconds):
    """Use equal, short measurements for the visible and hidden app."""
    if not 20 <= seconds <= 45:
        raise ValueError("Use 20 to 45 seconds per measurement")
    return [("gui-foreground", "Thermals", False, seconds),
            ("gui-hidden", "Overview", True, seconds)]


def missing_tui_collectors(report, *, windows=False):
    """The foreground TUI owns four long-lived sub-minute collector processes."""
    prefix = "sd300:" if windows else "collector:"
    observed = report.get("diagnostic_live_role_cost") or {}
    return [topic for topic in ("activity", "slow", "connections", "diagnostics")
            if prefix + topic not in observed]


def mac_window_matches(report, boundary, hidden):
    """A small auxiliary window alone cannot establish that the dashboard was visible."""
    count = report.get(f"visible_window_count_at_{boundary}")
    sizes = report.get(f"visible_window_sizes_at_{boundary}")
    if type(count) is not int or not isinstance(sizes, list):
        return False
    if hidden:
        return count == 0 and not sizes
    # AppKit's minimum frame size in gui-macos/Application.swift, in points.
    return count >= len(sizes) and any(
        isinstance(size, dict)
        and type(size.get("width")) is int and size["width"] >= 650
        and type(size.get("height")) is int and size["height"] >= 420
        for size in sizes
    )


def resource_verdict(report, version, *, frontend, hidden=False, windows=False, darwin=False, seconds=45):
    if frontend not in ("tui", "gui") or (frontend == "tui" and hidden):
        raise ValueError("Invalid resource measurement mode")
    exception = version in ("4.0.0", "4.0.1")
    goals = {"cpu_percent_one_core": 1 if hidden else 2, "rss_mib_max": 150}
    if windows:
        goals["private_mib_max"] = 300
    if darwin:
        goals["footprint_mib_max"] = 300
    limits = goals.copy()
    policy = "original-resource-targets"
    if exception:
        limits.update(cpu_percent_one_core=3 if hidden else 4, rss_mib_max=200)
        policy = f"v{version}-operator-resource-ceilings"
    elif release_margin_enabled(version):
        limits = {name: goal + (1 if name == "cpu_percent_one_core" else 2)
                  for name, goal in goals.items()}
        policy = "release-margin"
    failures = []

    def finite(value):
        return type(value) in (int, float) and math.isfinite(value) and value >= 0

    if darwin:
        if frontend == "gui":
            for boundary in ("start", "end"):
                if not mac_window_matches(report, boundary, hidden):
                    failures.append(f"mac_window_at_{boundary}")
        footprint = report.get("footprint_mib_max")
        if (not finite(footprint) or footprint == 0 or report.get("footprint_unavailable_reads") != 0
                or report.get("footprint_gate") is not (footprint <= goals["footprint_mib_max"])):
            failures.append("incomplete_or_failed_footprint")

    for field, limit in limits.items():
        value = report.get(field)
        if not finite(value) or value > limit:
            failures.append(field)
    elapsed = report.get("measured_seconds")
    if not finite(elapsed) or elapsed < seconds:
        failures.append("measurement_duration")
    samples = report.get("samples")
    if type(samples) is not int or samples < 1:
        failures.append("samples")
    if report.get("build") != "release":
        failures.append("release_build")
    if report.get("passed") is False or report.get("failure") or report.get("diagnostic_only"):
        failures.append("functional_or_diagnostic_failure")
    original = {k: v for k, v in report.items() if k.endswith("_gate")}
    cpu_key = "foreground_cpu_gate" if frontend == "tui" and windows else "cpu_gate"
    for key in [cpu_key, "rss_gate"] + (["private_gate"] if windows else []):
        if type(report.get(key)) is not bool:
            failures.append("missing_original_" + key)
    if frontend == "tui":
        failures.extend("missing_collector_" + topic for topic in missing_tui_collectors(report, windows=windows))
        if report.get("terminal_restored") is not True:
            failures.append("terminal_restored")
        # The Windows ConPTY harness proves bounded shutdown before restoration.
        if not windows and report.get("clean_shutdown") is not True:
            failures.append("clean_shutdown")
    elif report.get("clean_shutdown") is not True:
        failures.append("clean_shutdown")
    return {
        "policy": policy,
        "goals": goals,
        "limits": limits,
        "original_gates": original,
        "failures": failures,
        "passed": not failures,
    }
