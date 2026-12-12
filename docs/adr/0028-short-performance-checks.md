# ADR 0028 — Short performance checks and release limits

December 11, 2026. Applies to stable releases starting with 4.2.0.

The operator requested checks of about a minute each and tolerance for small performance misses. We chose one percentage point for CPU, two MiB for memory and two milliseconds for timing. Reports preserve the original goals. For example, 17.113 ms exceeds the 16.7 ms drawing goal and fits the 18.7 ms release limit.

Use 45 seconds per terminal, visible app and hidden app measurement.
Allow up to 15 seconds of Windows warmup. Release limits are 3% of one
logical core in the foreground, 2% hidden, 152 MiB peak RSS and 302 MiB
private memory or physical footprint. Frame p95 is limited to 18.7 ms,
input p95 to 52 ms and the longest ordinary refresh to 102 ms. Keep
original goals and results in reports.

The same rules apply across all supported platforms. ADR 0027 separately covers Mac page drawing and pointer navigation in 4.2.0 only. Keyboard input and live refresh use the limits above. Missing readings required by a test, incomplete samples, lost input, failed exports and shutdown errors still fail.

Each of the four window and audience combinations now samples ten ordinary refreshes. The nearest-rank 95th percentile of ten samples is the slowest one. Navigation and keyboard sample counts stay at their previous values. The Windows installer tests, signing and exact-source CI remain required. Short resource tests give less evidence about gradual memory growth than the retired long tests. Preserve earlier measurements with their original durations.
