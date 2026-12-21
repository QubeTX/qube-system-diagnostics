# Task #ux4

Imported from Completed

- [x] **Clarify the SD-300 terminal dashboard and ship 4.2.2** - Published 5cbcf2b via PR #23. Verified public downloads, migration and installer lifecycle. (done 2026-12-14) (owner codex) #ux4

TT;DR: Give terminal users a useful next step, more room for process names and clear inspector focus. Deploy the tested patch.

## Why

The first line reports collection details. Names clip in a fixed column and the focus change is easy to miss.

## Scope

Keep the nine tabs, filtering, pause, explicit availability, Technician evidence and shared readings intact.

## Plan

Prepare guidance in the terminal model, adapt the visible process columns and mark focus with text and styling. Exercise both modes and qualify the composite release.

## Acceptance

A compact terminal shows guidance, distinguishable process names and explicit keyboard focus. Publish only after the existing functional and performance gates pass.

## Verification

- [x] Check compact and wide layouts, unavailable readings, long names, filter and focus transitions.
- [x] Run local tests, real terminal checks and package validation.
- [x] Verify hosted CI, performance and Windows installers before merge.
- [x] Verify publication, public package integrity and lifecycle checks.

## Status

Done. Published and verified 4.2.2 at 5cbcf2b with operator authorization on 2026-12-14.

## Activity

- 2026-12-14 — [Read-only verification](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49446220800) passed Linux migration from 2.0.6, managed and fresh installs, updates, uninstalls and all 26 attestations. All 59 public digests and six installer URLs matched. The published crate passed interactive checks at 80, 119, 120 and 140 columns. The public Mac app and package matched the signed draft. Isolated repair restored the original binaries and uninstall kept the export. No change to the existing installation. The published tag stays at 5cbcf2b. (agent: codex)

- 2026-12-14 — [Publication](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49445248400/attempts/1) released 5cbcf2b on GitHub and crates.io. The Linux updater could not resolve the new crate after 34 seconds. Attempt 2 skipped the already-public version. [Read-only run 49446220800](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49446220800) on verification branch 7a5db2c replays the unmodified final step with the public tag and assets. Check migration, uninstall, fresh install and all attestations. Track sparse-index timing and handling of public releases on retry in future release maintenance. (agent: codex)

- 2026-12-14 — [Full run 49434818301](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49434818301) and [release CI 49440186836](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49440186836) passed all 17 jobs each. All 18 hosted resource checks passed. Hosted ARM Mac terminal CPU was 2.225%, over the original 2% goal. On 5cbcf2b, 1,512 terminal actions passed with a maximum of 29.848 ms. The hosted Mac tests passed ADR 0032. Compact Intel still exceeded local limits at 46.537 ms live draw p95 and 104.125 ms maximum page time. Both Mac architectures passed the package tests. The signed universal draft passed local notarization, staple and signature verification. Compare its public bytes after qualification. (agent: codex)

- 2026-12-14 — PR [repeat](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49434862437/attempts/2) passed all 17 jobs. Same 4a0130f275bb app, Intel wide p99 87.222 ms and maximum 190.373 ms. Before merge the 15 hosted measurements and three M6 measurements met the release limits. Intel terminal CPU 2.130%, GNU x64 hidden 1.139% and musl visible/hidden 2.316%/1.320% missed original goals. Hosted ARM Mac repeat still queued. [PR #23](https://github.com/QubeTX/qube-system-diagnostics/pull/23) merged as 5cbcf2b, identical tree 2c992ebd. Monitor [CI](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49440186836) and [Release](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49440186693). (agent: codex)

- 2026-12-14 — PR [first attempt](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49434862437/attempts/1) on a2956f1 missed ADR 0032 in the 1180-wide Intel window. Two keyboard actions took 255.763 and 270.800 ms. The other windows passed, including a single 485.458 ms compact Apple Silicon delay. All exported reports and shutdowns passed. Repeated only job 152183563828 to test whether the same artifact 4a0130f275bb stalls again. Full qualification attempt 2 retries the runner cancellation separately. (agent: codex)

- 2026-12-14 — [Windows 49434822654](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49434822654) passed the four composite installer routes for a2956f1 including rollback and migration. [PR CI 49434862437](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49434862437) passed 1,512 terminal actions. Intel Unicode Help p95 measured 58.454 ms, max 114.054 ms, over the 52 ms p95 target. The same executable (2a8eebdc5202) in [full CI 49434818301](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49434818301) measured 8.187 and 10.343 ms. Preserve both observations. Job 152168926183 had no runner after 20 minutes. Retry that job on the same revision. (agent: codex)
- 2026-12-14 — On the physical M6 at a2956f1, 45-second CPU for the terminal, foreground app and hidden app measured 1.467%, 1.059% and 0.183% of one core. Peak summed RSS measured 43.22, 134.64 and 84.86 MiB. All three passed the original goals including launch CPU and footprint. (agent: codex)

- 2026-12-14 — Release CLI 55f80e81f3c7 passed normal and ASCII PTY runs plus interactive checks at 80, 119, 120 and 140 columns. The extreme unavailable row initially lost the start of the distinguishing suffix. Splitting the name evenly passed with mixed-width characters, the largest PID and both readings unavailable. Next verify on native hosts. (agent: codex)
- 2026-12-14 — Local format, strict Clippy, 237 root tests, 20 engine tests, release build, six target checks, dist plan, Cargo dry run, version pins, clean and offline SDK restores, distribution checks and Apple Silicon app self-test passed. Zig required the compatible 26.5 SDK framework and include paths and ReleaseFast for AppKit linkage. All 11 build steps and 84 tests passed, two skipped. Strict bindings passed. (agent: codex)

- 2026-12-14 — Started from 40d94ca. The reported controls identify the terminal dashboard. Check both sides of the persistent inspector breakpoint. (agent: codex)
