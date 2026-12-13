# ADR 0031 — Mac performance checks on shared runners

Accepted December 13, 2026 for stable versions from 4.2.1. The operator
authorized a standing change where the old limits proved unrepresentative.
This supersedes the release decision in [ADR 0029](0029-mac-page-response.md)
only for GitHub-hosted Mac jobs. Local Mac checks still enforce ADR 0029.
The 4.2.0 decision in ADR 0027 remains expired.

[ADR 0032](0032-hosted-mac-window-samples.md) supersedes this decision and
retains these results in each hosted report.

## Evidence

The [Windows handoff](../agents/handoff/2026-12-13-001-sd300-mac-timing.md)
compared [branch CI](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49121649265)
and [PR CI](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49121564087).
Within each architecture the app, engine and CLI were identical. The failing
widths swapped on both architectures. All windows passed the control checks.
A [separate AppKit program](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49119537265)
took up to 132.43 ms to change a few controls without the SD-300 engine.

The M6 foreground trace opened a populated Processes table in 11.19 ms.
Median times for the 19 returns and 40 live updates were 3.37 and 7.13 ms.
A wide hosted Apple Silicon return took 122.217 ms, including 95.723 ms
submitting the display update with only 12.480 ms of CPU in that step.
A wide Intel return took 130.370 ms including 123.928 ms of main-thread
CPU. Waiting explains some delays. Counting only CPU would conceal them.

## Decision

A shared runner must still show fast ordinary work and bound visible delays.
Measure from the input or live request to the full AppKit display commit.
Include every first visit and all waiting. Assess every window, mode and
action separately, using nearest ranks rounded up.

| In each group | Required on GitHub-hosted Macs |
| --- | --- |
| Clicks and shortcuts | At least 36 of 45 clicks and 16 of 20 shortcuts within 52 ms |
| Individual pages | At least half the visits to each destination within 52 ms for each input method |
| Live drawing | At least 16 of 20 within 18.7 ms and 19 of 20 within 52 ms |
| Total elapsed time | At least 43 of 45 clicks, 19 of 20 shortcuts and 19 of 20 live updates within 102 ms |
| Longest action | Neither elapsed time nor active work may exceed 250 ms on any sample |

Four in five keeps the existing fast targets for routine work. Half the
visits to a page means at least three of its five clicks, so a persistently
slow section cannot hide in the total. The 95% limit keeps nearly all
responses within the former single-action budget. The quarter-second ceiling
limits exceptional stalls to one quarter of the live sampling interval.
This permits occasional pauses that a user can notice. It does not establish
physical scanout time or waive missed input, failed focus, clipping,
bad data, lost selection, missing exports or an unclean exit.

Apply the hosted rule only to explicitly requested, paired GitHub Actions
measurements. Recompute each verdict from the ordered samples after
validating the revision, architecture, binary hashes, measurements and
functional results. Keep the physical verdict and its limits in each report.
Only the combined report can qualify a release. The hosted result appears in
`hosted_timing`, and `release_accepted` includes the complete control checks.
There is no change to the local, CPU, memory, terminal, Windows or Linux
requirements, the release workflow, or the required installer and source checks.

## Verification and alternatives

Replaying 33 distinct, complete hosted windows across the two app builds
per architecture with the selection fix gave the following results. The
sample includes repeats of failures and cannot predict a pass rate.
Original measurements and prior workflow conclusions stand.

| Architecture | Windows | Within the local limits | Within the hosted limits |
| --- | ---: | ---: | ---: |
| Apple Silicon | 15 | 9 | 15 |
| Intel | 18 | 5 | 9 |

The hosted rules still reject the 337 ms first Processes visit, the 281 ms
shortcut, and the runs with sustained slow clicks. We rejected subtracting
time spent waiting, excluding first visits, and retrying a check until it
passes. Keep the original performance goals in
[the target list](../next-version-targets.md). Track machine-specific results
in [#r16](../../.tasks/tasks/r16.md) and physical checks in
[#mac](../../.tasks/tasks/mac.md). See the [technical](../../CHANGELOG.md)
and [plain language](../../HUMAN_CHANGELOG.md) changelogs.
