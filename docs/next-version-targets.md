# Next-version targets: preserve the original SD-300 goals

Recorded at the operator's explicit request on 2026-09-23. These are the goals
for the next development version, including targets temporarily relaxed for v4.
ADR 0018 records the subsequent operator-authorized 4.0.1 updater correction;
the same ceilings apply to that patch and expire immediately afterward.
Owner: Codex; progress is tracked by #r16 (responsiveness), #r17 (resources),
and the existing physical-device/accessibility tasks. This document does not
claim that every target has already been achieved.

ADR 0021 separately authorizes nonblocking performance evidence for the EULA-only 4.0.2 release. Numeric targets and failed benchmark verdicts stay unchanged; the exception expires after exactly 4.0.2. Codex retains #r16/#r17 as the owned follow-up.

ADR 0025 separately permits the overview release 4.1.0 with documented performance overruns and deferred full resource/physical 200% display evidence. Original goals and failed verdicts remain unchanged. This exception expires after exactly 4.1.0; Codex owns the remaining work in #r16/#r17/#ext.

For 4.2.0, [ADR 0027](adr/0027-macos-420-release-decision.md) records the specific Mac navigation and Intel terminal CPU results accepted for release. Codex tracks the original goals in #r16 and #r17.

## Release limits from 4.2.0

Use 45 seconds per terminal, visible app and hidden app measurement.
From 4.2.1, Windows and Mac app and terminal checks allow 15 seconds
for startup. Mac reports also show CPU and peak memory from launch.
Linux measures from launch. Release limits are 3% of one
logical core in the foreground, 2% hidden, 152 MiB peak RSS and 302 MiB
private memory or physical footprint. Drawing p95 is limited to 18.7 ms,
input p95 to 52 ms and the longest ordinary refresh to 102 ms. From
4.2.1, local Mac page changes use input p95 and a 102 ms maximum per response.
The Mac drawing limit applies to live updates. Keep original goals and
results in reports. Require fully visible Mac content at both measured
sizes and verify rapid returns with both a 650 × 420 content area and
the smaller content area inside the minimum 650 × 420 frame.
See ADRs 0027 through 0030.
[ADR 0032](adr/0032-hosted-mac-window-samples.md) covers
GitHub-hosted Macs only. In each window, require 80% of clicks and
shortcuts within 52 ms, 80% of live draws within 18.7 ms and 95% of
all 170 responses within 102 ms. Check each page and mode, allow at most
one action over 250 ms and reject any over 500 ms. Report ADR 0031 too.

## Original performance goals

| Measurement | Original target, restored after 4.0.1 | Temporary 4.0.0 / 4.0.1 ceiling |
|---|---:|---:|
| Foreground CPU, CLI/TUI/GUI including owned children | ≤2% of one logical core | ≤4% |
| Hidden GUI CPU including owned children | ≤1% of one logical core | ≤3% |
| Peak summed working set / RSS | ≤150 MiB | ≤200 MiB |
| Private memory / commit | ≤300 MiB | Unchanged |
| Frame-work p95 | ≤16.7 ms | ≤100 ms |
| Input receipt-to-presentation p95 | ≤50 ms | ≤100 ms |
| Ordinary refresh maximum | ≤100 ms | ≤100 ms; observed 4.0.1 Intel 116.583 ms accepted in ADR 0020 |

ADR 0020 records the operator's acceptance of the specific published 4.0.1 Intel
refresh result on 2026-09-24. It does not create a broader ceiling or change the
original target, benchmark verdicts or future release policy.

The exceptions in ADRs 0016/0017 and the corrective extension in ADR 0018 apply
to **4.0.0 and 4.0.1 only**, including on macOS. The test policies automatically
restore the original limits for every other version, including 4.0.2. Preserve original verdicts as well as release-policy
verdicts; a waived overrun remains an overrun against the long-term target.

Measure release builds with exact GUI/engine/CLI identities and native runtimes.
Use aligned before/after workloads and the same methodology. Include terminated
owned helpers in CPU accounting. Measure resources with no visual observer,
debugger, competing build or UI automation attached. Retain foreground and hidden results, clean shutdown, memory trends, handle/descriptor and
child counts. Instrumented frame/input tests run separately. Record startup,
collector duration, missed samples and input/render latency; do not invent
additional numeric limits for measures that had none in the accepted plan.

## Measurement accuracy and data availability

- Use monotonic elapsed intervals and stable device/process identities. First
  samples, resets, replacement, resume and PID reuse must not fabricate spikes.
- Preserve unavailable, unsupported, denied, error and contradictory fields.
  Never turn inaccessible data into measured zero or repeat stale samples as new.
- Keep DNS duration separate from actual ICMP RTT; blocked ICMP alone is not
  proof of unavailable internet. Keep actual units, source and capture age visible.
- Sort/filter complete inventories before selecting visible rows. Timestamp
  histories and preserve gaps; never splice different sensors into one history.
- Expand trustworthy native provider coverage deliberately. Validate readings
  against independent OS counters over aligned windows with recorded tolerances.
  Parser fixtures and same-driver comparisons do not prove physical accuracy.

## Reliability and cross-platform parity

- Keep input/render paths free of slow collection. Use bounded latest values,
  one active provider, skipped overdue ticks, finite histories and retry backoff.
- Bound helper execution, output, inherited-pipe draining and cancellation;
  terminate owned descendants and join workers before GUI engine unload.
- Surface provider failures and recovery with actual freshness. Distinguish
  pressure, hardware-reported faults and incomplete observations centrally.
- Preserve Windows x86-64, both macOS architectures, Linux GNU x86-64/ARM64,
  and Linux musl x86-64. Both frontends consume the same diagnostic truth while
  retaining independent sessions, mutable state and settings namespaces.
- Keep native accessibility and duplicate-input fixes, complete keyboard
  operation, readable compact/wide layouts, truthful pause-view, reduced motion,
  ASCII/no-color fallbacks and responsive search/selection/inspection.

## Optional tools, compatibility and release evidence

- ND-300 remains independently installed and explicitly invoked. Preserve
  partial results, warning/failure outcomes, bounded cancellation and supported
  public-interface compatibility. Never trigger repairs or speed tests through
  a diagnostic refresh. SpeedQX retains its separate time/data and M-Lab consent.
- Install helpers or elevate bounded read-only probes only after explicit
  consent. Preserve existing ownership and useful unprivileged monitoring.
- Retain schema-1 defaults, nullable schema-2 measurements, shared redaction,
  bare CLI chooser, lifecycle/exit contracts and terminal restoration.
- Maintain deterministic failure fixtures and real PTY/native tests on all six
  targets. Qualify install, update, rollback, repair and uninstall as a composite
  CLI plus branded clickable application. Preserve settings and optional-tool
  ownership. Verify public bytes, checksums, attestations, crate and stable routes.
- Exercise the actual last public updater across engine ABI/schema changes as
  well as synthetic-prior fixtures. Public 4.0.0 verification found the real
  3.1.3 ABI-1 rejection and a Windows PowerShell update-check defect; preserve
  the recovery instructions and track correction/qualification in #p4h.
- Keep unavailable physical-device, screen-reader and tray acceptance explicit;
  hosted runs do not replace physical-device proof. Formal Lean/TLA+ exploration
  remains a separate future-version task (#frm), as requested by the operator.

## Baseline evidence

The [v4 qualification record](qualification/v4/README.md) retains complete
native timing/resource results, earlier failures, the Windows soak and exact
candidate identities. Use the final public release manifest to connect those
candidate measurements to the released product; do not label candidate runs as
measurements of newly downloaded public bytes.
