# ADR 0029 — Mac page response and live drawing

December 13, 2026. Applies to stable releases starting with 4.2.1 on macOS.
This supersedes the Mac page-switch timing rule in [ADR 0028](0028-short-performance-checks.md).
The operator authorized a standing adjustment where the measurements support one.

## Decision

A page change includes the input event, the background request for readings,
the updates to AppKit controls, layout, drawing and submission to Core Animation.
Time the whole operation until the selected page is ready. A sidebar highlight
alone cannot finish a measurement. Opening Processes requires visible, populated
rows. Check focus, accessible values, the selected section and the native controls.

For each window size and mode, apply the existing 52 ms input limit separately
to clicks and keyboard shortcuts at the 95th percentile. Every single page
change must finish within 102 ms, the same maximum as an ordinary update.
Keep the original frame and input results in the report, including failures.
A page change can span multiple frames. It no longer has to complete within
one 18.7 ms drawing interval as well as meeting the input limit.

Apply the 18.7 ms drawing limit to live updates at the 95th percentile. Keep
the 102 ms maximum on both drawing time and total elapsed time for every live
update. Windows, Linux, terminal, CPU, memory and all functional requirements
are unchanged. The [4.2.0 exception](0027-macos-420-release-decision.md) expires
with that release.

## Why

At 18 clicks, rounding the 95th percentile rank up selected the slowest
click. That made a single 18.826 ms page change fail the whole check on the M6.
[Hosted comparison](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49089230788)
found every compact Apple Silicon response below 27 ms in both runs. Both failed
the single-frame test. Wide Intel also showed a 1,008 ms delay including 919 ms
before the click reached the sidebar. The new maximum catches stalls like that
even if the other inputs are fast. Spacing out clicks by 80 ms did not reliably
improve results. No such delay is used.

## First use and live readings

Start the interaction check with the same 15-second launch period as the Mac
CPU check. Record when the initial readings arrived, check the live Overview
and confirm focus. Do not visit any other page during that interval. Include
the first click on every section in the measured results. The production app
has no added delay.

In a [comparison on the same machines](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49093096946),
both Intel sizes passed after the launch interval and missed a limit when
tested immediately. Both Apple Silicon sizes still missed timing limits in
both orders. The launch interval defines when normal use begins. It does
not eliminate all variation on shared hosts.

Record main-thread CPU time separately to distinguish work from waits. The
clock for a page or update continues through those waits. Check elapsed and
drawing time against every recorded update when combining the reports.

## Measuring early use and returning to a page

The [PR check](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49094174178)
and [direct check](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49094224082)
used matching binaries. Across eight initial windows and two individual repeats,
11 of 540 clicks exceeded 52 ms. All 11 came in the first mode. The worst was
146.704 ms on Intel. It remains a failure. Do not pool windows or modes.

The original three tours of nine pages measured only the burst before live
monitoring. At 27 clicks the second slowest determined the 95th percentile.
Keep those tours, then add two after the live Processes checks. Five tours are
the smallest whole number of tours that have at least two observations above
the 95th percentile rank. This measures early and later use without adding a
second launch or another timed wait. The limits stay fixed. Two responses above
52 ms out of 45 leave 95.6% within the limit. A third fails. Even one response
above 102 ms fails, including the first visit.

The native sidebar handles the press directly. Deliver the release to the same
window and verify both before another click. A local offscreen test observed
outstanding mouse releases with the old queued method. In the
[foreground comparison](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49096544881)
all four second launches passed and three first launches missed a limit, regardless
of the order of the two input methods. No hosted click began with a release
pending. Pairing the events checks correct delivery. It does not explain the
hosted delays or justify dropping any first results.

## Verification

Exercise all five tours and twenty shortcuts without discarding the first visit.
Require continuous click numbers from the sidebar and the transition from
Processes into the fourth tour. Recompute counts, maxima and nearest-rank
percentiles from all the ordered responses. The 43rd of 45 clicks and 19th
of 20 shortcuts must each meet 52 ms. Measure on the callback that presents the controls instead
of polling every millisecond. Keep the original starting point and flush the
pending drawing transaction before stopping the clock. Physical scanout is
outside this measurement.

Hosted checks still require both widths, both modes and twenty live refreshes
per mode. The local two-width check retains ten refreshes per group to keep
the check close to one minute including launch. A release needs all twelve groups, matching revision and
binary hashes, clean shutdown, both private exports and successful functional
checks. A quick return to Processes in the minimum-size window must retain the
last choice, whether the user clicks or presses the shortcut.

## Verify the actual window

The Apple Silicon runner opened a 1024 × 768 point desktop with only
1024 × 681 points of usable space. [Checking the live frames](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49110173539)
found the requested widths, but each window was 684 points tall including
its title bar. The 1180-point frame also extended beyond the desktop. Intel
showed the expected 1180 × 788 frame. Earlier measurements describe what
ran on those hosts. They cannot prove the full content size.

On a GitHub-hosted Mac only, run the interaction test in a temporary display
mode if the original desktop is too small for the larger window. Use the
smallest suitable mode of at least 1280 × 960 points. Quartz restores the
desktop when the wrapper exits, including on a failed check. The
[display trial](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49110580250)
confirmed 950 × 788 and 1180 × 788 frames on Apple Silicon and restored
the original desktop on both machines. It left the larger Intel desktop
alone. Wide Apple Silicon and Intel still missed timing limits. Changing
the desktop establishes coverage. It does not excuse delays.

Check the actual content and usable desktop before each mode and when
recording each timing group. Require fully visible 950 × 760 and 1180 × 760
content in both modes. Repeat the quick return to Processes once with
650 × 420 content and once with a 650 × 420 outer frame. The title bar
reduces the height available for the controls in the latter test. Save
both measurements per host and verify the dimensions again when combining
reports. The app and local test command never change display settings.
