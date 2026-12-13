# ADR 0032 — Measure the frequency of delays in each hosted Mac window

Accepted December 13, 2026 under the operator’s standing authorization to
adjust tests to the observed hardware. For stable versions starting at 4.2.1,
this supersedes the hosted timing decision in [ADR 0031](0031-hosted-mac-responsiveness.md).
The physical Mac still uses [ADR 0029](0029-mac-page-response.md).

## Evidence

The [PR run](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49165729441)
and [full run](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49165811543)
tested identical Intel GUI, engine and CLI hashes. The first wide PR run took
301.015 ms to open Overview by keyboard. The same action took 19.840 ms on one
repeat. On the separate full run the User mode median for Processes changed
from 62.750 to 21.510 ms. The slowest visit on that repeat was Thermals at
345.293 ms. It included 242.91 ms waiting for delivery. Two live updates took
126 and 139 ms. Some delays also involved substantial main-thread CPU.
The physical M6 completed all 300 interactions within 15.418 ms.

Keep both initial failures and the failed repeat. A percentile from just 20
live updates changes sharply when the second slowest observation moves.
A separate [AppKit control test](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49119537265)
measured delays up to 132.43 ms without the monitor. These observations
support measuring the frequency of delays while retaining a firm upper bound.

## Decision

On GitHub-hosted Macs, use the 170 recorded actions per window. Never pool
different builds, architectures or widths. Include all first visits, waiting,
frame work and live requests. Use nearest ranks rounded up.

| Scope | Required |
| --- | --- |
| Each width, both modes | At least 72 of 90 clicks and 32 of 40 shortcuts finish within 52 ms. |
| Each destination and input method | A strict majority finish within 52 ms. That is six of ten clicks or eleven of twenty shortcuts to that page. |
| Each page in each mode | The median per input method stays within 102 ms. |
| Each mode and action type | At least 80% finish within 102 ms. |
| Live drawing in each width | At least 32 of 40 frames draw within 18.7 ms and 38 within 52 ms. |
| All actions in each width | At least 162 of 170 finish within 102 ms. At least 169 stay within 250 ms and none exceed 500 ms, counting both work and elapsed time. |

The last two limits keep a quarter-second pause below one percent of
observations and reject even a single action exceeding half the normal
one-second sampling interval. A passing hosted build can still show an
occasional noticeable pause. Whole-window timing cannot hide a consistently
slow page, one mode missing a destination on every visit, or repeated
quarter-second stalls. This adds no samples or test time.

Keep the full ADR 0031 verdict under `hosted_timing.previous`, the physical
verdict in `timing_passed`, and every raw timing. Recompute all results when
combining the two validated window reports. Only that combined report can
qualify. Keep full visibility, process selection, focus, rapid return, exports,
shutdown and matching source and binary checks mandatory. CPU, memory,
installer, terminal, Windows and Linux rules remain unchanged. There is no
release exception.

## Verification

Replayed 52 distinct complete hosted windows, deduplicated by the raw groups.
The sample includes reruns of failures and cannot predict a pass rate.

| Architecture | Windows | Physical limits | ADR 0031 | ADR 0032 |
| --- | ---: | ---: | ---: | ---: |
| Apple silicon | 24 | 13 | 23 | 24 |
| Intel | 28 | 8 | 16 | 24 |

Four Intel reports still fail. Two contain repeated quarter-second pauses.
The others miss the live drawing limits. Historical workflow verdicts stand.
The test suite checks both sides of every limit, rejects a second long pause
across modes, and verifies that saved results cannot override raw samples.
Track hosted and physical interactions in #r16 and resources in #r17.
