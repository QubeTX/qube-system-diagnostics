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

## Verification

Exercise the nine pages three times and twenty real shortcuts without discarding
the first visit. Recompute the reported counts, maxima and nearest-rank percentiles
from all the ordered responses. The 26th of 27 clicks and 19th of 20 shortcuts
must each meet 52 ms. Measure on the callback that presents the controls instead
of polling every millisecond. Keep the original starting point and flush the
pending drawing transaction before stopping the clock. Physical scanout is
outside this measurement.

Hosted checks still require both widths, both modes and twenty live refreshes
per mode. The local two-width check retains ten refreshes per group to keep
the check close to one minute including launch. A release needs all twelve groups, matching revision and
binary hashes, clean shutdown, both private exports and successful functional
checks. A quick return to Processes in the minimum-size window must retain the
last choice, whether the user clicks or presses the shortcut.
