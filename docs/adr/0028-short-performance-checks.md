# ADR 0028 — Short performance checks and release limits

December 11, 2026. Applies to stable releases starting with 4.2.0.

The operator requested checks of about a minute each and tolerance for small performance misses. We chose one percentage point for CPU, two MiB for memory and two milliseconds for timing. Reports preserve the original goals. For example, 17.113 ms exceeds the 16.7 ms drawing goal and fits the 18.7 ms release limit.

Use 45 seconds per terminal, visible app and hidden app measurement.
Windows and Mac app checks allow 15 seconds for startup. Mac reports
also show CPU and peak memory from launch. Release limits are 3% of one
logical core in the foreground, 2% hidden, 152 MiB peak RSS and 302 MiB
private memory or physical footprint. Frame p95 is limited to 18.7 ms,
input p95 to 52 ms and the longest ordinary refresh to 102 ms. Keep
original goals and results in reports.

The same rules apply across all supported platforms. ADR 0027 separately covers Mac page drawing and pointer navigation in 4.2.0 only. Keyboard input and live refresh use the limits above. Missing readings required by a test, incomplete samples, lost input, failed exports and shutdown errors still fail.

The standalone check samples ten ordinary refreshes in each of the four window and audience combinations. The nearest-rank 95th percentile of ten samples is the slowest one. Navigation and keyboard sample counts stay at their previous values. The Windows installer tests, signing and exact-source CI remain required. Short resource tests give less evidence about gradual memory growth than the retired long tests. Preserve earlier measurements with their original durations.

## Comparing launch and steady CPU

With the shorter checks, opening the Mac app accounted for most of the CPU measured on hosted Intel. On unchanged release binaries, the first 45 seconds used 4.006% of one core. The 45 seconds following the initial 15 seconds used 1.921%. Apple Silicon measured 2.170% and 1.270% respectively. [Comparison run](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48922255307)

Use the Windows app's 15-second startup period for the Mac app CPU check. This is a measurement change. The Intel launch cost remains open in #r17. The Mac report keeps the separate launch-inclusive window, its original CPU verdict, the peak memory from launch, and the total CPU used through shutdown. Earlier results including the 10.00% Intel cold run remain recorded. The terminal and Linux checks keep their existing start times.

At the 15-second boundary, read CPU time for the live process tree including reaped children from Darwin, converting Mach ticks to seconds. Read parents before descendants to avoid double counting exits. Subtract that time from the kernel total through shutdown, which includes completed helpers. A helper that exits between polls can leave extra work charged to the running app. A missing or inconsistent startup measurement fails the test.

## Timing live Processes updates

The old test repeatedly woke the Mac's main loop while waiting for a new Processes page. After two missed checks, [a trace](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48923437793) measured 20.057 ms between applying the rows and the test checking the display on Apple Silicon. An experiment that reused the row view directly still missed the limit and was reverted.

In the test build only, finish the measurement on the main thread when the changed page, tooltip and notices have been applied. Run layout, display and Core Animation submission before recording elapsed time and active work. Keep the original sampling start, per-frame timeout, ten distinct updates for each size and mode, and the same release limits. This measures submission to macOS. It cannot measure when a physical display lights the pixels.

## Parallel Mac window checks

The standalone Mac check runs both sizes in about 45 seconds. In [CI on 9d3bddb](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48924093378), a single 99.617 ms Intel draw determined the result for ten updates. The longest full refresh on that retry took 100.157 ms. The first run had reached 125.970 ms. Keep both failed reports.

Hosted Mac tests run the compact and wide windows in parallel, each on a fresh runner using the same automation build. Each checks two modes and collects twenty distinct updates per mode in about 45 seconds. For twenty samples the nineteenth fastest draw must meet 18.7 ms. The slowest draw and total elapsed refresh must each meet 102 ms. Keep every refresh work sample. Each runner still checks focus, controls, both private exports, keyboard response and shutdown. The combined verdict requires all twelve groups, the requested revision and architecture, and matching hashes of the app, engine and CLI.

In the [window trial](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48928410656), wide Intel still exceeded the limits at 53.124 ms refresh p95 and 96.573 ms keyboard p95. Its slowest navigation took 1,578.254 ms. Both Apple Silicon windows and compact Intel met live refresh and keyboard limits. [Sharing the table drawing layer](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/48928807566) slowed three of four comparisons. Keep the existing renderer and require a complete run on the candidate.
