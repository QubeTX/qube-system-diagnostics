# ADR 0030 — Measure Mac terminal CPU after startup

December 13, 2026. Applies to stable releases from 4.2.1. This extends
[ADR 0028](0028-short-performance-checks.md) to the Mac terminal.
The 4.2.0 exception in [ADR 0027](0027-macos-420-release-decision.md) has expired.

## Why

The terminal used to include the first inventory scan in every Mac CPU
decision. The Mac app and both Windows interfaces already gave the same
work 15 seconds to start. A [45-second run](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49099306197)
recorded 3.264% on Apple Silicon, above 3%. A
[repeat with collector measurements](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49101220519)
recorded 1.770%. Both launch-inclusive results stand.

We measured both intervals in the same terminal session on each machine.
The [hosted comparison](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49101634032)
and local M6 used the same release builds as the original run.

| One logical core | First 45 seconds | 45 seconds after startup |
|---|---:|---:|
| Hosted Intel | 3.680% | 1.947% |
| Hosted Apple Silicon | 1.682% | 1.181% |
| M6 | 1.431% | 1.262% |

The Intel result shows why the distinction matters. Starting the monitor once
can move a short average across the release limit even when normal use meets
the original goal. Raising the limit would also allow a lasting CPU increase.
Extending the test to dilute startup would cost more time on every Mac.

## Decision

For each Mac interface, launch once. Keep the CPU reading from the first
45 seconds, the reading from seconds 15 to 60 and the average over the full
run. Apply the CPU limit to the second reading. The first two intervals
overlap. This adds no wait to the product. Use the same method for both
versions in a comparison. Linux keeps its existing measurement from launch.

Keep the foreground goal of 2% of one core and the release limit of 3%.
The hidden app goal is 1% with a 2% limit. Show the original verdicts for
both intervals. Include all workers, normal shutdown and peak memory from
launch. Peak resident memory remains limited to 152 MiB and physical
footprint to 302 MiB. Startup costs can still grow independently of running
CPU. Report them alongside each decision and track increases in
[#r17](../../.tasks/tasks/r17.md).

## Dashboard visibility

A foreground app measurement needs an on-screen dashboard at the start
and end of the running interval. Record the bounds even on failure. Count
a normal window owned by the app only if it reaches the dashboard minimum
of 650 × 420 points. A smaller window can coexist with the dashboard.
Hidden measurements require no visible normal windows. Apply both checks
to saved Mac GUI reports as well. Keep the existing window count test
for the legacy comparison app. Terminal measurements have no app window.

An [earlier M6 run](https://github.com/QubeTX/qube-system-diagnostics/pull/21)
recorded just a 129 × 151 point window. Its CPU reading cannot establish
the cost of displaying the dashboard. The next run showed the dashboard at
1180 × 788 points. This check protects the measurement without increasing
the CPU or memory limits.

## Verification

Read CPU for the parent, live descendants and already reaped children from
Darwin at the two checkpoints. Subtract startup from the final family total
returned by wait4 after shutdown. Record actual monotonic durations.
Recompute all three averages and the two original verdicts. Reject missing,
reversed, incomplete or inconsistent readings. Require activity, connections,
diagnostics and slow collectors at both ends of the running terminal check.
A missing collector, failed shutdown, failed terminal restoration or profiler
run cannot qualify. Keep failed runs with their original evidence.
