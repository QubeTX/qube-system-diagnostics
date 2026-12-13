TT;DR: Physical macOS acceptance of the released v3 product when Mac hardware access returns: installed app behavior, notarization experience, tray/status item, accessibility, and PKG lifecycle on real Intel and/or Apple Silicon.

## Why
Hosted macOS builds, preflight, and PKG qualification cannot prove user-facing app behavior, Gatekeeper/notarization experience, or long-lived lifecycle on real hardware. Temporary Mac access ended before v3.

## Plan
Install the public PKG on real hardware; verify `sd300` TUI and `sd300 gui`, status-item lifecycle, launch-at-login, update/repair/uninstall through the managed shell path, redacted export, and basic VoiceOver behavior (named canvas + documented TUI fallback).

## Impact
Converts hosted-only macOS evidence into physical acceptance.

## Acceptance
The documented physical checklist passes on at least one real Mac.

## Verification

- 2026-12-13 — [4.2.1](https://github.com/QubeTX/qube-system-diagnostics/releases/tag/v4.2.1) at 40d94ca passed [the publishing workflow](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49177810853) and [both Mac package tests](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49176273140). Verified 59 public files, all 26 signed subjects and the 417 files in the source archive. All 164 crate files matched the dry run. A separate Cargo install produced an ARM64 sd300. All 19 stable download routes matched. The original temporary 4.2.0 repair at 15:19:13 Central triggered DYLD before the self-test. I removed the engine again in a separate fresh 4.2.1 home. The CLI returned code 2 and a repair instruction. Update restored all three executable hashes. Uninstall kept an export and left the personal install untouched. No new crash report appeared.

- 2026-12-13 — The [PR](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49170049244), [full run](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49170163507) and [Windows installers](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49170207990) passed on the tree for 40d94ca. The physical M6 passed 300 actions and five incomplete-bundle probes. On one earlier attempt the initial focus and live-data check ended before timing. The unchanged app passed with foreground verification. Its CLI and engine matched the files measured on 11d8e3f.

- 2026-12-13 — On 11d8e3f, both Windows installer jobs passed in [49165815390](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49165815390). Verified Global and Corporate MSI and EXE, rollback, migration from 2.0.6 and the six package checksums. Each Windows build matched its own manifest. The Linux packages had 522 regular files, including 516 runtime inventory entries. The GNU packaged GUI and engine code matched the staged files used for timing. The musl artifact only contained the package and checksum.

- 2026-12-13 — 11d8e3f, M6. A clean release build reproduced the measured CLI byte for byte (c58f336b3ce6). The real CLI and the installation check declined to launch with a missing, empty, directory or broken-link engine, or a missing executable. A complete bundle passed its live self-test. The scanner returned 95 sourced temperatures plus a 32.85 °C drive, a stopped fan, five storage volumes and 25 capabilities. Both schemas passed.

- 2026-12-13 — A temporary 4.2.0 repair removed the engine and macOS recorded a missing-library abort before the app could enter its self-test. Repair restored the files. The regression test failed on ab7058f. With the fix, missing and empty engines, a directory in place of the library and a missing executable all prevented discovery. A separate launch marker confirmed neither Open nor the self-test ran. The complete app passed a live check.

- 2026-12-13 — The M6 ran the release build of ab7058f. Verified 180 clicks, 80 shortcuts, 40 live redraws, both minimum sizes, rapid return, exports and shutdown. Slowest action 19.183 ms. All 252 ASCII and Unicode terminal actions passed. The scanner returned 95 temperatures plus SSD temperature, fan percentage and 25 capabilities. Both the drive comparison and duplicate sensor test passed.

- 2026-12-13 — Followed [the Windows handoff](../../docs/agents/handoff/2026-12-13-001-sd300-mac-timing.md) and checked the c512d4d M6 trace against the current product sources. The first populated Processes display took 11.19 ms. The median across 19 returns was 3.37 ms. Forty live updates took a median 7.13 ms. The executable, engine and CLI hashes still match.

- 2026-12-13 — [Mac verification record](https://github.com/QubeTX/qube-system-diagnostics/commit/eb82d0b) reports passing local M6 controls and compact navigation. Checked the remote history. PR #22 includes 5d7269a from PR #20, and eb82d0b adds records to f3e3e3d without changing the app. The Windows installation remains the earlier 4.2.1 candidate.

- 2026-12-13 — Verified f3e3e3d and [the proposed merge](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49121564087) have identical source trees. The only change since c512d4d affects the terminal test and its records. The foreground M6 completed 260 page changes and 40 updates. Its worst click, shortcut and drawing p95 results were 7.826, 3.199 and 7.685 ms. Selection, immediate mouse and keyboard returns, focus, exports and clean exit passed. The default and extended reports accounted for 95 sourced temperatures and one separate SSD reading. In [49121649265](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49121649265) all four hosted windows passed the controls, both minimum sizes and the full content checks. Verified all 680 timings and the identities of both repeats. Two timing failures remain in #r16. All 90 local policy and measurement tests and 17 version checks passed. Rechecked [v4.2.0](https://github.com/QubeTX/qube-system-diagnostics/releases/tag/v4.2.0), the crate and the [live download page](https://reports.qubetx.com/sd300). The active ARM64 CLI, universal app and engine matched the published files. The PKG signature and notarization passed. Keep PR #22 in draft. No change to the release or installation.

- 2026-12-13 — The M6 passed all 260 page changes and 40 live updates on c512d4d. Slowest switch 13.042 ms. Both minimum sizes, selection, shortcuts, focus, exports and quit passed. Two Intel terminal Overview responses in [run 49118221371](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49118221371) took 55.751 and 58.273 ms, with decoder CPU of 53.591 and 56.275 ms. [Replaying identical output](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49120244085) matched all 2,202 Intel updates and resizes and all 2,195 on the M6. Glyph reuse saved 46.6% and 49.8% of Intel decoder CPU. Check both styles on every target.

- 2026-12-13 — [Dual Intel trace on b7d85f1](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49116835372) showed that rebuilding the full screen while waiting for Help slowed the test itself. Checking the title and corners on incoming output cut the 95th percentile from 55.493 to 8.537 ms and 28.571 to 13.698 ms. Local checks passed for all 120 Help changes, 156 window layouts and 72 immediate returns to Processes. Recheck both terminal modes and the four hosted Mac windows.

- 2026-12-13 — [PR CI on 0315a71](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49111147399) caught a compact return failure on all four Macs. On the M6, filtering to the same process after leaving for Memory left the row highlighted but cleared the model on five of six visits. The shared table emitted no new selection event. With the same harness, CLI and engine, clearing the highlight on completed page changes gave six correct selections and 12 correct quick returns. A second offscreen run at 650 × 388 content preserved 72 filtered returns and 36 page visits, five Overview actions and six groups with 97 thermal rows. Both native ARM64 builds passed their self-tests. Require selection to clear when Memory appears, then check the same process identity after each compact return. Keep focus, filter and row failures distinct.

- 2026-12-13 — The installed 4.2.0 and 3f19e04 candidate CLI both returned 95 sourced temperatures, one stopped fan and 25 capabilities on the M6. The signed installed GUI and rebuilt native app passed ARM64 self-tests. No installed files changed. The candidate passed 36 normal and 30 immediate resize transitions per terminal style after correcting the stale-row match. The Windows and three Linux interaction checks passed on [0315a71](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49111147399). GNU x86-64 took 13.011 ms and [11.838 ms](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49111264959) drawing the same group that previously took 19.254 ms with the same binary. The original miss stands. Complete the two Mac window checks.

- 2026-12-13 — The [desktop measurement](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49110173539) on 27d67a6 showed 950 × 684 and 1180 × 684 Apple Silicon frames throughout 96 samples per size, despite a requested content height of 760. Intel had a full-height 1180 × 788 window. The [temporary mode test](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49110580250) verified full height in 97 and 96 Apple Silicon observations and restored both original desktops. Intel kept its display. The M6 offscreen minimum frame had 650 × 388 content. Verified 72 filtered returns, 36 ordinary visits, five Overview actions, six sensor groups and 97 readings there. The ARM64 automation wrapper, 80 script tests, product version checks and workflow validation passed. Check real focus and private exports on both hosted architectures using the dimensions reported by AppKit.

- 2026-12-13 — Tested 27d67a6 on the M6 in both modes at 950 and 1180 points, including compact returns at 650 × 420. All 180 clicks, 80 shortcuts and 80 live updates passed with a 14.565 ms longest page switch. The installed and proposed terminals completed 216 combined visits across three sizes. [PR #21](https://github.com/QubeTX/qube-system-diagnostics/pull/21) supplied the dashboard check. Both CPU timing and real dashboard dimensions must now qualify. Verify both Mac architectures on the combined source.

- 2026-12-13 — Rechecked installed e271148 using the macOS accessibility tree. All eight cards exposed labels and current values. Fan speed showed 30% and 0% at different times. The fan card opened Thermals and Fan 1 filtered the inventory to Fans. Command-7 and Command-F focused the Processes search and filtering found the GUI and collectors. Command-1 returned to Overview. Settings displayed the menu bar and background options enabled and login disabled. No startup settings changed. Test spoken feedback separately.

- 2026-12-13 — The explicit M6 inventory test failed twice on e9546dc. Five mounted kernel images were unrecognized. Checking both IOKit classes kept one real disk with all 17 media present. Median health scan time fell from 26.697 ms to 5.811 ms in ten pairs. Both physical tests, six disk classification cases, 233 root tests, 20 engine tests, native and automation builds and their self-tests passed. The rebuilt Mac showed 95 temperature readings with sources, a fan reading and drive health. The compact test retained the filter across 72 quick returns. Verify both hosted Mac builds.

- 2026-12-13 — The [full navigation check](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49098449559) on 8977dfe passed after an Apple Silicon repeat. The M6 kept all four terminal collectors at both boundaries of the 45-second running interval and restored the terminal cleanly. Hidden app CPU reached 0.473% from launch and 0.174% after startup. Peak RSS was 101.19 MiB and physical footprint 21.52 MiB. All 75 local tests and 17 version checks passed. Check the Mac reports against [ADR 0030](../../docs/adr/0030-mac-terminal-cpu.md) and verify the packaged executable identities before closing this cycle.

- 2026-12-13 — On bbc9f02 the offscreen M6 check used both modes at 650 × 420. All 72 filtered returns, 36 regular destinations, five Overview links and six thermal groups passed. The 156 layout checks retained 95 temperature channels, one drive health reading and the fan. The fan showed 32% at 2,668 RPM under load. [Foreground Mac checks](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49094224082) passed both widths, both private exports and clean shutdown after the wide Apple Silicon timing repeat. Recheck the longer route with no change to the shipping build.

- 2026-12-13 — [PR 22](https://github.com/QubeTX/qube-system-diagnostics/pull/22) at 5266b4d passed all 12 groups on the M6. At 650 × 420 both a click and Command-7 kept the filtered Processes selection. [CI](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49091026829) kept both returns, exports and clean shutdown on all four Mac windows. The local icon experiment passed the first 27 clicks before losing focus. A later attempt completed five groups before the window was minimized. Neither partial run qualified. Offscreen AppKit controls retained distinct receiving and sending arrows in light and dark mode. Check the final build on both Mac architectures.

- 2026-12-13 — M6 with 5d7269a and a native regression check failed with “The return click to Processes was ignored.” Both mouse and shortcut returns passed at 650 × 420 after the fix. That run later lost focus under load. Another attempt timed out during live updates. Diagnostic 9eee861 in [49090921213](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49090921213) now checks the active process filter and selected row and reports refresh timeouts with the window and sampling state. Recheck the full run on a quiet M6.

- 2026-12-12 — Published e271148 from #19 after exact CI 48945807366 passed all 17 jobs. Windows 48946535003, macOS 48946535041 and Linux 48946534953 passed. Run 48950622675 published the crate and GitHub release and passed the public upgrade path. Verified 59 asset hashes, 26 signed subjects, the signed PKG and all 17 download links after site deployment 483df8b. Updated the M6 managed installation from 4.1.0. The CLI, app and engine matched the published files. Gatekeeper accepted the app and the engine self-test reported aarch64. Both GUI opens used one process. The installed terminal passed 36 section, mode and size checks in each of the standard and ASCII runs. Both restored the terminal. The live scan found 95 temperatures and a stopped fan at 0%. Native PKG lifecycle tests ran on both hosted Mac architectures.

- 2026-12-12 — PR #18 merged as b3a32bb after all 17 jobs in 48938450926 passed. The isolated M6 installation passed update from 4.1.0, checksum rejection, repair, 36 terminal checks, sensor collection and uninstall. GitHub cancelled job 150527653731 before checkout in Release 48941414513 because macOS 14 ARM64 is unsupported. Verified the updated plan changes only that runner and rejects the old configuration.

- 2026-12-11 — On 12df5c2 with the new Mac Overview, the M6 passed all 12 groups, including 72 pointer changes, 80 shortcuts and 40 live updates. Compact Processes took at most 14.131 ms, keyboard drawing reached 4.426 ms and refresh reached 9.964 ms. Tested Overview links, stopped and missing fans, mixed units, idle traffic, both exports and clean exit.

- 2026-12-11 — The physical M6 completed all groups in 43.29 seconds. Compact Processes drew in 15.333 ms or less and the longest refresh took 10.264 ms. After adding the per-column checks the first group passed, then the screen locked before CPU. The original Mac CLI archive contained 155 local Rust dependency paths. An isolated cargo-dist build remapped all 155. The new pre-upload guard rejected the original archive and passed the rebuilt CLI.

- 2026-12-11 — PR 18 at b93d8d1. Windows and Linux passed. Both window sizes verified exports, focus and clean shutdown on both Mac architectures. The physical M6 still reported 95 valid temperatures and one fan. GitHub, crates.io, the production page and guide all show 4.1.0. The login shell and installed app agree. The notarized app passed Gatekeeper and the ARM64 engine self-test.

- 2026-12-11 — On 9d3bddb the physical M6 passed all twelve groups in 43.40 seconds, including focus, compact Processes, both exports and shutdown. All compact Processes visits drew within 15.607 ms. Test-only changes preserve product binaries. The ARM64 automation build, self-test and distribution checks passed.

- 2026-12-11 — 149a865 passed the 43.88 s physical M6 test. Compact Processes took at most 14.690 ms. Both modes, both widths, keyboard focus, both exports and clean shutdown passed. Release build 0bed235 used 1.34% visible and 0.13% hidden after startup. Including launch the first 45 seconds measured 1.54% and 0.36%. Peak RSS was 138.98 MiB visible and 93.92 MiB hidden.

- 2026-12-11 — CI 48919171586 reported ETXTBSY on Linux ARM64. Switched to a read-only helper fixture. The three worker protocol tests passed on the M6. Recheck all native platforms.

- 2026-12-11 — Installed candidate 0bed235 in an isolated M6 home. Verified both frontends, 95 temperatures, one fan, compact controls, exports, repair, update and uninstall. Windows installer run 48900885051 passed.

- 2026-12-11 — On macOS 15 the native header clipped Actions and Inspector at their intrinsic sizes. Full AppKit frame sizing displayed both titles. Run 48898419745 exercised their visible bounds on all nine compact pages on both Intel and Apple Silicon. Both exports and shutdown passed. The original navigation limits still failed.

- 2026-12-11 — Exact ff970d9 Windows installers passed all four lifecycle tests in 48892177451. M6 compact Processes focus and all four visits passed. Hidden resources passed. Foreground summed RSS and the return to CPU missed their targets.

- 2026-12-11 — The M6 app displayed both CPU and GPU series names, including every letter of the purple GPU label. Native label bounds, isolated exports and clean closure passed in the physical interaction check. Run 48889409249 verified closure and exports on both hosted Mac architectures. Navigation still exceeds the frame limit.

- 2026-12-11 — The M6 exposed 47 valid HID readings under 38 product names. The fixed worker returned all 47 identities in 20 consecutive captures and 95 total temperature channels plus one fan. Both TUI audience modes retained the distinct rows.

- 2026-12-11 — Quitting during an in-flight diagnostic helper now restores the physical M6 terminal and reaps the helper. The original release executable left that helper running with parent PID 1. Both the isolated end-to-end check and the worker regression passed after the fix.

- 2026-12-11 — In Windows run 48877675718 the original restricted PowerShell fixture passed with both output methods at its original deadline. Run 48876178804 had timed out in this fixture on the GUI runner while the Windows Rust job passed. A later failure will identify the shell and output method.

- 2026-12-11 — The 4c9b480 candidate passed fresh managed install, missing-engine repair, damaged-checksum rollback, upgrade from published 4.1.0, independent GUI self-test, 36 terminal section/mode/size combinations and composite uninstall in a fresh M6 home. Both GUI architecture slices and engines matched CI 48871712868. The private test used an ad hoc universal app. The real home still runs public 4.1.0.

- 2026-12-11 — The full half-hour M6 hidden run on 314f056 passed at 0.156% CPU and 103.91 MiB peak summed RSS. Window visibility and clean shutdown passed.

- 2026-12-11 — On 314f056 the physical M6 passed 900 seconds each of Thermals and terminal monitoring. It averaged 1.281% and 1.728% CPU respectively, with peak summed RSS of 148.52 and 58.42 MiB. Four persistent collectors ran. Both apps exited cleanly and terminal restoration passed.

- 2026-12-11 — The native health collector matched the complete diskutil physical inventory, model and health state on this M6. The named-disk route returned the same device and the partition route was rejected. The abb685e collector returned no SSD temperature. The candidate returned a live temperature without elevation. ARM64 build, engine self-test, path scan and Intel C compilation passed.

- 2026-12-11 — Compact User Processes took 15.140 ms in the unlocked M6 repeat. Technician navigation from Processes to CPU took 17.923 ms compact and 17.903 ms wide. All exports and shutdown passed.

- 2026-12-11 — On 61fd208 the terminal ran for 900.054 seconds, with all four persistent workers, at 1.911% CPU, 61.47 MiB summed RSS and 23.14 MiB physical footprint. Terminal restoration and shutdown passed. In PR CI 48841146584, committing the first hosted Thermals-to-Drivers frame took 173.891 ms. Combining the backing layers of each table row was rejected after physical navigation exceeded the frame limit.

- 2026-12-11 — The M6 completed compact and wide navigation in both modes, keyboard switching, live refresh, both exports and shutdown. Retained the original cohort thresholds. Full CI 48838955945 was requested on f1c7c8b. The four persistent processes are present in the normal executable retest.

- 2026-12-11 — Physical foreground qualification observed both modes and widths. Existing install, repair and removal checks passed in an isolated prefix. The newest control layout awaits a foreground rerun after the Mac locked.

- 2026-12-11 — A physical M6 exercised the native Disk, GPU and Network disclosures in a 650 × 420 AppKit window and matched 7, 4 and 49 live detail rows respectively. This in-process control test does not establish foreground input timing.

- 2026-12-11 — Apple signing preflight passed on Intel and Apple Silicon for f6f5257. Five physical M6 volumes matched the prior collector before and after writing a temporary file.

- 2026-12-11 — The current-candidate 900-second run passed at 1.519% CPU, 148.859 MiB peak summed RSS and 45.269 MiB footprint. Find, expanded Memory details, accessible card labels, compact navigation, both exports, and clean shutdown were exercised before detecting the locked display.

- 2026-12-11 — The physical memory summary opens its native detail table and preserves the swap and module readings. The two redacted exports and shutdown pass. A before/after static collection on the M6 produced identical system, memory, display and network payloads.

- 2026-12-11 — Native and reference inventory names match on the M6 for two audio endpoints, one Bluetooth controller, seventeen HID devices and eight network ports. The native host regression test, both Rust suites, Clippy and the ARM64 GUI self-test pass.

- 2026-12-11 — Physical M6 hidden mode passes its complete half-hour run. The candidate using per-provider framework loading independently enumerates one active display, one GPU and 86 valid temperature channels, and reads nominal thermal pressure and a stopped fan.

- 2026-12-11 — Both installed components and both public version channels remain at 4.1.0 while 4.2.0 is qualifying.

- 2026-12-11 — Filter-controls native qualification passed compact controls, preferences, grouped thermals, mixed fan/drive fixtures and both exports. Timing and full resource checks remain open.

- 2026-12-11 — Root tests, engine tests, Clippy and the native build self-test pass. Compact navigation reaches all nine sections in both audiences.
- [x] Read-only installed 4.1.0 baseline on macOS 27.2.1 with 12 logical CPUs and 40 temperature channels.
- [ ] M6 collector accuracy, full GUI and TUI parity, resource and latency targets, and exact-candidate CI.
- [ ] Physical install/update/uninstall lifecycle passes
- [x] Verify the published crate and public release, public installer checksums and stable routes. Update the installed Mac CLI and application from those released bytes and launch both.
- [ ] GUI interaction and status-item behavior pass
- [ ] Notarization/Gatekeeper first-run experience is clean

## Status

4.2.1 is public and installed on the M6. The missing-engine repair now completes without a crash. Keep the separate accessibility and login checks open.

## Activity

- 2026-12-13 — After a GitHub upload failure on both Macs, a [fresh run](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49176273140) verified the draft and completed on the same SHA. The normal shell update moved the M6 from 4.2.0 to 4.2.1 with unchanged preferences. A second check reported current. Gatekeeper accepted the signed, notarized app and PKG. The shell-resolved CLI and all 42 app files matched public downloads. Two Open calls reused a visible native process and its engine. After unlock, the installed app exposed nine sections and eight Overview readings including storage, networking and cooling. The snapshot returned 95 temperatures, a fan at 0%, and the internal SSD at 29.85 °C. [Site update](https://github.com/QubeTX/qube-machine-report-homepage/pull/42) 5b48905 is live. Ten guide pages, seven installer links, both scripts, and all three platform switches and copy buttons passed desktop and phone checks. Keep the existing shell owner. Track optional physical PKG, VoiceOver and login checks separately.

- 2026-12-13 — Merged #20, #21 and #22 at 40d94ca. [Release](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49173585205) and [CI](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49173585166) started from that commit. Keep main unchanged until the tag is live. Recheck the repaired app in a disposable home, then verify both installed frontends.

- 2026-12-13 — 11d8e3f, qualification-only Windows installers. The Windows handoff concerns 4086031, not the published package. Recheck the signed app and real update path on the M6 using the public files.

- 2026-12-13 — 11d8e3f. The isolated 4.2.0 repair was the source of the loader abort at 15:19:13 Central. The installed copy was unchanged. Check the public installer in a temporary home before updating the real Mac.

- 2026-12-13 — The [previous candidate](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49162392407) passed but the temporary installation exposed a real repair bug. Repeat all required checks on the fix. Exercise the public repair in an isolated home and compare crash reports.

- 2026-12-13 — ab7058f on the physical Mac passed after isolating the foreground window. Earlier launches lost focus before sampling. The next check compares the published CLI, app and engine with their downloads.

- 2026-12-13 — Verify the new physical run, then confirm the signed public package and both installed frontends after publication. Earlier AppKit checks in eb82d0b and PC records in fdb5854 are retained.

- 2026-12-13 — Linked [the Mac investigation](../../docs/agents/handoff/2026-12-13-001-sd300-mac-timing.md) to #r16. Compare the existing hosted reports with a foreground trace on the M6. Physical accessibility and package checks remain separate. (agent: codex)

- 2026-12-13 — Verified f3e3e3d and [the proposed merge](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49121564087) have identical source trees. The only change since c512d4d affects the terminal test and its records. The foreground M6 completed 260 page changes and 40 updates. Its worst click, shortcut and drawing p95 results were 7.826, 3.199 and 7.685 ms. Selection, immediate mouse and keyboard returns, focus, exports and clean exit passed. The default and extended reports accounted for 95 sourced temperatures and one separate SSD reading. In [49121649265](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49121649265) all four hosted windows passed the controls, both minimum sizes and the full content checks. Verified all 680 timings and the identities of both repeats. Two timing failures remain in #r16. All 90 local policy and measurement tests and 17 version checks passed. Rechecked [v4.2.0](https://github.com/QubeTX/qube-system-diagnostics/releases/tag/v4.2.0), the crate and the [live download page](https://reports.qubetx.com/sd300). The active ARM64 CLI, universal app and engine matched the published files. The PKG signature and notarization passed. Keep PR #22 in draft. No change to the release or installation.

- 2026-12-13 — The M6 passed all 260 page changes and 40 live updates on c512d4d. Slowest switch 13.042 ms. Both minimum sizes, selection, shortcuts, focus, exports and quit passed. Two Intel terminal Overview responses in [run 49118221371](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49118221371) took 55.751 and 58.273 ms, with decoder CPU of 53.591 and 56.275 ms. [Replaying identical output](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49120244085) matched all 2,202 Intel updates and resizes and all 2,195 on the M6. Glyph reuse saved 46.6% and 49.8% of Intel decoder CPU. Check both styles on every target.

- 2026-12-13 — [Dual Intel trace on b7d85f1](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49116835372) showed that rebuilding the full screen while waiting for Help slowed the test itself. Checking the title and corners on incoming output cut the 95th percentile from 55.493 to 8.537 ms and 28.571 to 13.698 ms. Local checks passed for all 120 Help changes, 156 window layouts and 72 immediate returns to Processes. Recheck both terminal modes and the four hosted Mac windows.

- 2026-12-13 — [PR CI on 0315a71](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49111147399) caught a compact return failure on all four Macs. On the M6, filtering to the same process after leaving for Memory left the row highlighted but cleared the model on five of six visits. The shared table emitted no new selection event. With the same harness, CLI and engine, clearing the highlight on completed page changes gave six correct selections and 12 correct quick returns. A second offscreen run at 650 × 388 content preserved 72 filtered returns and 36 page visits, five Overview actions and six groups with 97 thermal rows. Both native ARM64 builds passed their self-tests. Require selection to clear when Memory appears, then check the same process identity after each compact return. Keep focus, filter and row failures distinct.

- 2026-12-13 — The installed 4.2.0 and 3f19e04 candidate CLI both returned 95 sourced temperatures, one stopped fan and 25 capabilities on the M6. The signed installed GUI and rebuilt native app passed ARM64 self-tests. No installed files changed. The candidate passed 36 normal and 30 immediate resize transitions per terminal style after correcting the stale-row match. The Windows and three Linux interaction checks passed on [0315a71](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49111147399). GNU x86-64 took 13.011 ms and [11.838 ms](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49111264959) drawing the same group that previously took 19.254 ms with the same binary. The original miss stands. Complete the two Mac window checks.

- 2026-12-13 — The [desktop measurement](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49110173539) on 27d67a6 showed 950 × 684 and 1180 × 684 Apple Silicon frames throughout 96 samples per size, despite a requested content height of 760. Intel had a full-height 1180 × 788 window. The [temporary mode test](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49110580250) verified full height in 97 and 96 Apple Silicon observations and restored both original desktops. Intel kept its display. The M6 offscreen minimum frame had 650 × 388 content. Verified 72 filtered returns, 36 ordinary visits, five Overview actions, six sensor groups and 97 readings there. The ARM64 automation wrapper, 80 script tests, product version checks and workflow validation passed. Check real focus and private exports on both hosted architectures using the dimensions reported by AppKit.

- 2026-12-13 — Tested 27d67a6 on the M6 in both modes at 950 and 1180 points, including compact returns at 650 × 420. All 180 clicks, 80 shortcuts and 80 live updates passed with a 14.565 ms longest page switch. The installed and proposed terminals completed 216 combined visits across three sizes. [PR #21](https://github.com/QubeTX/qube-system-diagnostics/pull/21) supplied the dashboard check. Both CPU timing and real dashboard dimensions must now qualify. Verify both Mac architectures on the combined source.

- 2026-12-13 — Rechecked installed e271148 using the macOS accessibility tree. All eight cards exposed labels and current values. Fan speed showed 30% and 0% at different times. The fan card opened Thermals and Fan 1 filtered the inventory to Fans. Command-7 and Command-F focused the Processes search and filtering found the GUI and collectors. Command-1 returned to Overview. Settings displayed the menu bar and background options enabled and login disabled. No startup settings changed. Test spoken feedback separately.

- 2026-12-13 — The explicit M6 inventory test failed twice on e9546dc. Five mounted kernel images were unrecognized. Checking both IOKit classes kept one real disk with all 17 media present. Median health scan time fell from 26.697 ms to 5.811 ms in ten pairs. Both physical tests, six disk classification cases, 233 root tests, 20 engine tests, native and automation builds and their self-tests passed. The rebuilt Mac showed 95 temperature readings with sources, a fan reading and drive health. The compact test retained the filter across 72 quick returns. Verify both hosted Mac builds.

- 2026-12-13 — The [full navigation check](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49098449559) on 8977dfe passed after an Apple Silicon repeat. The M6 kept all four terminal collectors at both boundaries of the 45-second running interval and restored the terminal cleanly. Hidden app CPU reached 0.473% from launch and 0.174% after startup. Peak RSS was 101.19 MiB and physical footprint 21.52 MiB. All 75 local tests and 17 version checks passed. Check the Mac reports against [ADR 0030](../../docs/adr/0030-mac-terminal-cpu.md) and verify the packaged executable identities before closing this cycle.

- 2026-12-13 — On bbc9f02 the offscreen M6 check used both modes at 650 × 420. All 72 filtered returns, 36 regular destinations, five Overview links and six thermal groups passed. The 156 layout checks retained 95 temperature channels, one drive health reading and the fan. The fan showed 32% at 2,668 RPM under load. [Foreground Mac checks](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49094224082) passed both widths, both private exports and clean shutdown after the wide Apple Silicon timing repeat. Recheck the longer route with no change to the shipping build.

- 2026-12-13 — [PR 22](https://github.com/QubeTX/qube-system-diagnostics/pull/22) at 5266b4d passed all 12 groups on the M6. At 650 × 420 both a click and Command-7 kept the filtered Processes selection. [CI](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49091026829) kept both returns, exports and clean shutdown on all four Mac windows. The local icon experiment passed the first 27 clicks before losing focus. A later attempt completed five groups before the window was minimized. Neither partial run qualified. Offscreen AppKit controls retained distinct receiving and sending arrows in light and dark mode. Check the final build on both Mac architectures.

- 2026-12-13 — M6 with 5d7269a and a native regression check failed with “The return click to Processes was ignored.” Both mouse and shortcut returns passed at 650 × 420 after the fix. That run later lost focus under load. Another attempt timed out during live updates. Diagnostic 9eee861 in [49090921213](https://github.com/QubeTX/qube-system-diagnostics/actions/runs/49090921213) now checks the active process filter and selected row and reports refresh timeouts with the window and sampling state. Recheck the full run on a quiet M6.

- 2026-12-12 — Published e271148 from #19 after exact CI 48945807366 passed all 17 jobs. Windows 48946535003, macOS 48946535041 and Linux 48946534953 passed. Run 48950622675 published the crate and GitHub release and passed the public upgrade path. Verified 59 asset hashes, 26 signed subjects, the signed PKG and all 17 download links after site deployment 483df8b. Updated the M6 managed installation from 4.1.0. The CLI, app and engine matched the published files. Gatekeeper accepted the app and the engine self-test reported aarch64. Both GUI opens used one process. The installed terminal passed 36 section, mode and size checks in each of the standard and ASCII runs. Both restored the terminal. The live scan found 95 temperatures and a stopped fan at 0%. Native PKG lifecycle tests ran on both hosted Mac architectures.

- 2026-12-12 — PR #18 merged as b3a32bb after all 17 jobs in 48938450926 passed. The isolated M6 installation passed update from 4.1.0, checksum rejection, repair, 36 terminal checks, sensor collection and uninstall. GitHub cancelled job 150527653731 before checkout in Release 48941414513 because macOS 14 ARM64 is unsupported. Verified the updated plan changes only that runner and rejects the old configuration.

- 2026-12-11 — On 12df5c2 with the new Mac Overview, the M6 passed all 12 groups, including 72 pointer changes, 80 shortcuts and 40 live updates. Compact Processes took at most 14.131 ms, keyboard drawing reached 4.426 ms and refresh reached 9.964 ms. Tested Overview links, stopped and missing fans, mixed units, idle traffic, both exports and clean exit.

- 2026-12-11 — The physical M6 completed all groups in 43.29 seconds. Compact Processes drew in 15.333 ms or less and the longest refresh took 10.264 ms. After adding the per-column checks the first group passed, then the screen locked before CPU. The original Mac CLI archive contained 155 local Rust dependency paths. An isolated cargo-dist build remapped all 155. The new pre-upload guard rejected the original archive and passed the rebuilt CLI.

- 2026-12-11 — PR 18 at b93d8d1. Windows and Linux passed. Both window sizes verified exports, focus and clean shutdown on both Mac architectures. The physical M6 still reported 95 valid temperatures and one fan. GitHub, crates.io, the production page and guide all show 4.1.0. The login shell and installed app agree. The notarized app passed Gatekeeper and the ARM64 engine self-test.

- 2026-12-11 — On 9d3bddb the physical M6 passed all twelve groups in 43.40 seconds, including focus, compact Processes, both exports and shutdown. All compact Processes visits drew within 15.607 ms. Test-only changes preserve product binaries. The ARM64 automation build, self-test and distribution checks passed.

- 2026-12-11 — 149a865 passed the 43.88 s physical M6 test. Compact Processes took at most 14.690 ms. Both modes, both widths, keyboard focus, both exports and clean shutdown passed. Release build 0bed235 used 1.34% visible and 0.13% hidden after startup. Including launch the first 45 seconds measured 1.54% and 0.36%. Peak RSS was 138.98 MiB visible and 93.92 MiB hidden.

- 2026-12-11 — The M6 passed compact Processes, focus, sensor checks and an isolated installation. The release and installation in the real account are pending. CI 48919171586 reported ETXTBSY on Linux ARM64. Switched to a read-only helper fixture. The three worker protocol tests passed on the M6. Recheck all native platforms.

- 2026-12-11 — Recorded the 4.2.0 release scope in ADR 0027. The M6 passed compact Processes navigation and focus, foreground memory, the terminal workload, the managed install lifecycle and sensor checks. Release qualification is in progress.

- 2026-12-11 — Use native alignment insets for dashboard controls. The M6 reports zero insets for the two affected buttons. Compare the physical chart renderer and recheck the shipping window after the M6 terminal measurement on ca43c86.

- 2026-12-11 — Verify the native installer and terminal on the M6. Qualify the Intel-tested terminal notifications through the ordinary PR matrix.

- 2026-12-11 — Fixed the clipped thermal legend seen in the M6 screenshot. Built and self-tested the production and qualification ARM64 apps. Check the new app in the sustained visible and hidden profiles.

- 2026-12-11 — On 053fa8b the M6 installer passed fresh install, engine repair, checksum rollback, upgrade from public 4.1.0, GUI self-test and 36 terminal interactions. Both universal app slices matched CI 48883075364. The hardware scan then identified nine missing same-name HID channels. Compare each live service by registry ID and keep the model-specific provider gated to Mac18,1.

- 2026-12-11 — PR CI 48881901257 passed the hosted Ubuntu Rust suite but the unrelated Microsoft APT feed returned HTTP 403 when installing fish. Limit that setup step to Ubuntu distribution sources and retain the native fresh-shell discovery test.

- 2026-12-11 — The physical M6 terminal passed at 1.629% CPU and 62.58 MiB over 900.20 seconds with wake-driven input, including all four persistent collector roles, restoration and shutdown. All 36 PTY combinations passed. Hosted Intel CPU remains above target in 48877165876.

- 2026-12-11 — M6 GUI foreground, terminal and hidden resource gates passed. The next foreground trace on 4c9b480 was blocked by the locked display. Earlier unlocked keyboard focus, both compact Processes modes and redacted exports passed.

- 2026-12-11 — Both native Mac builds in 48863147328 exported redacted data and shut down cleanly. First Drivers frame work measured 238.469 ms on Apple Silicon and 230.887 ms on Intel.

- 2026-12-11 — On the unlocked M6, both compact Processes visits were within 14.094 ms in User mode and 6.957 ms in Technician mode. The return to CPU in compact Technician mode took 17.490 ms, both exports passed, and the app shut down cleanly. PR #18, abb685e, CI 48855785565.

- 2026-12-11 — 21093b2 retained the Mac interaction and foreground resource failures. Both hosted Apple Silicon and Intel completed native interaction and export checks with navigation overruns in run 48847775216.

- 2026-12-11 — The physical M6 passed all twelve GUI interaction cohorts and the full TUI resource test. Resolve hosted responsiveness and complete platform qualification before deployment. PR #18, run 48841146584.

- 2026-12-11 — All twelve focused interaction cohorts passed on the M6 with AppKit row reuse. Finish terminal CPU and native platform checks before publication and installation. PR #18, previous candidate f1c7c8b.

- 2026-12-11 — PR #18 at c9e5d7c passed physical compact User navigation at 15.190 ms. The native metric-cell trial measured 14.079 ms in compact User mode, 16.700 ms in compact Technician mode and exceeded 16.7 ms in both wide windows. Exports, keyboard navigation and shutdown passed.

- 2026-12-11 — Both audience modes passed keyboard, exports and clean shutdown on the unlocked M6. Finish navigation timing, full resource gates, public release and managed installation. Baseline PR #18 at 12b6a81 and CI 48781460970.

- 2026-12-11 — On d49ade9 the physical M6 detected attaching a volume, a 4 MiB change in free space and removal through one persistent worker. Exercise the new summary pages on both Mac architectures.

- 2026-12-11 — On f6f5257 the hosted native Mac checks exercised both exports and all navigation cohorts. Physical M6 disk inventory and capacity matched the previous implementation before and after an actual file allocation. Recheck focused AppKit interaction and the public managed install.

- 2026-12-11 — A directly launched interaction binary received events while its window was inactive. The Mac reported a locked console. The qualification now stages the three exact executables together, opens the bundle with Launch Services and checks that its owned window receives focus. An unlocked desktop is required for the physical foreground verdict.

- 2026-12-11 — The platform root query returns the same three identity properties in 2,899 bytes instead of approximately 2.1 MB. The isolated scan peak fell from 18.48 to 7.66 MiB. Repeat the full Thermals run.

- 2026-12-11 — The actual device scan now uses CoreAudio and IOKit with structured fallbacks. The CPU page presents a single total reading. Fixtures distinguish unavailable drive temperatures, stale thermal samples and a measured zero-speed fan. Physical AppKit interaction verified both redacted exports.

- 2026-12-11 — The 4de0e8e source passes physical Mac functional navigation and exposes 86 valid temperature channels in the grouped dashboard. Physical foreground resource and hosted interaction gates are still open. After publication, use the existing managed update and validate the installed TUI and GUI.

- 2026-12-11 — The physical CPU summary exposes processor groups and total load, with a native disclosure for every individual processor reading. A mixed fan/SMART fixture and both redacted exports pass. Missing, active, abandoned and invalid Unix endpoint fixtures passed; qualification leaves any active app alone.

- 2026-12-11 — Windows native premerge run 48751758029 passed on 41ffbc0. Global and Corporate MSI and EXE tests passed installation, update-origin discovery, real version transitions, legacy MSI rollback and immutable public 2.0.6 migration. The final changed source still requires native qualification.

- 2026-12-11 — Signed-in dispatches started the Windows composite installer and native resource checks for 41ffbc0 (48751758029 and 48751805640). Physical M6 Thermals measured 1.333% CPU and 153.375 MiB RSS across 15 minutes. Investigate reported hidden-window visibility and remaining native timing failures before promotion.

- 2026-12-11 — Current AppKit panels passed complete functional navigation, both redacted exports and a two-minute physical resource smoke. Worst Mac navigation p95 29.579 ms still exceeds 16.7 ms. Gate release on functional installer checks, full resources, timing and verified public installation.

- 2026-12-11 — Operator requires publication, deployment and installation on this Mac before completion. GitHub latest, crates.io, the installed CLI and the installed app all report 4.1.0.

- 2026-12-11 — The M6 candidate verifies native settings, search, inspection, both redacted exports and all twelve interaction cohorts. The compact-cell build reached all nine sections by pointer at 650 by 420, then verified temperature units, search, inspection and both exports. PR #18 remains in qualification.

- 2026-12-11 — CI 48746362542 on 5efa7e5 exposed a Mac-only IOKit reference while compiling portable parser fixtures on other hosts. Restrict live hardware calls to macOS and preserve the shared fixtures.

- 2026-12-11 — Physical Mac18,1 HID inventory matched the registry utility for all 17 entries and their displayed fields. All 12 interaction cohorts completed in the table-update run. Refresh frame-work p95 7.88–9.28 ms. Previous candidate bf0ec43 and CI 48722407335 have no release exception.

- 2026-12-10 — Native libproc verified against owned IPv4 TCP and IPv6 UDP sockets. Physical 120 s foreground run with all required workers closed cleanly, 1.802% CPU and 154.516 MiB peak RSS. Original RSS gate remains open. Candidate TUI passed both modes and restored the terminal. PR #18 previously advanced to 10981c4.

- 2026-12-10 — Physical M6, AppKit source based on 0c7e7d1. All 12 grouped-layout interaction cohorts, accessible focus, thermal drill-down, and graceful shutdown passed. Latest keyboard latency p95 15.3–20.4 ms. Original frame-work gate still failed. Verified fresh schema-2 capture has 86 valid temperatures, range 30.7–78.0 °C. No release approval inferred from this functional result.

- 2026-12-10 — The screenshot exposed invalid PMU readings. The saved capture contains two firmware sentinel values among 88 reported channels. Reject invalid samples in the Mac collector before computing group temperatures. The AppKit sidebar now handles the whole row. All 12 physical interaction cohorts completed, but the first timing run remained over budget. The 60 s foreground run used 3.995% CPU and 156.906 MiB peak RSS. Track the active Mac layout and performance work here.

- 2026-12-10 — Compared the Mac18,1 CPU and GPU zones during separate loads. Read 88 temperature channels and confirmed fan percentage against the measured RPM and its 8250 RPM maximum. Compact pointer input still fails with the expected table under the pointer.
- 2026-12-10 — First native GUI resource smoke (30 s) closed cleanly with all four required foreground workers, CPU 4.976% and peak summed RSS 162.719 MiB. First interaction run completed six cohorts; failed to select CPU at compact width. Retain failures; instrument the native input target and run-loop timings. (agent: codex)
- 2026-12-10 — local candidate reads grouped cores, per-device GPU utilization and actual fan RPM. Fixed the false empty endpoint inventory using macOS lsof. Locked root and engine tests, root Clippy, and all version checks pass. GUI and qualification pending. (agent: codex)
- 2026-12-10 — baseline 8559a05, ARM64 sd300 4.1.0. Native perflevel groups are 2 Super, 4 Performance, 6 Efficiency. Baseline lacks a fan provider and GPU utilization. (agent: codex)
- 2026-07-22 12:35 — created by Fable from the standing handoff limitation (agent: fable)
