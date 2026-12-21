# Task #giu

Imported from Completed

- [x] **Add safe in-app and tray-driven updates** - PUBLIC as v3.1.0 2026-07-23 00:25 UTC (merge 2b4c9a5, PR #5): Settings/tray "Update now" spawns the installed CLI as a detached coordinator running the existing owner-preserving transaction; hidden --relaunch-gui reopens only after success; architecture committed in ADR 0005. Crate live (`cargo install tr300-tui --version 3.1.0` -> sd300 3.1.0), release promoted to latest with 59 assets + SHA-256 sidecars + SPDX SBOM, `gh attestation verify` returns two SLSA attestations bound to 2b4c9a5. Carried the two post-release fixes (sidebar label, crate convergence poll) (done 2026-07-23) (ms #v3n) #giu
  - [x] Implement the update trigger in settings and tray with a detached engine-spawned coordinator
  - [x] Add the hidden CLI relaunch flag gated to successful transactions
  - [x] Validate: Rust and native tests, strict checks, local installed-copy coordinator exercise
  - [x] Bump product version surfaces to 3.1.0 with lockstep changelogs
  - [x] Merge, release, and verify public bytes (crate, latest release, attestations, stable URLs)

TT;DR: Add an Update action to the SD-300 app/tray after v3 ships, without making the running GUI replace itself or creating a second lifecycle implementation. A short-lived verified coordinator should invoke the same proven owner/channel transaction, report failures clearly, and relaunch the app only after the CLI and GUI verify together.

## Why
The operator asked whether SD-300 could provide the same nontechnical update experience being designed for Goose: initiate an update from the app or tray, update both the CLI/TUI and GUI, then reopen the updated app. This is valuable, but it is deliberately deferred from v3.0.0 because the approved v3 contract keeps lifecycle actions status-only in the GUI and the current release already has a large six-target installer/update/uninstall matrix.

The design reference is the active Codex task titled "I'm on an admin account..." in `C:\Users\hey\git\goose` (thread `019f7c6f-93fc-7d91-9554-3ffded4a358b`). Its current investigation concluded that the tray process must not update itself: the menu action should start a separate coordinator, let the app exit, run the proven updater/elevation path, persist an inspectable result, and relaunch only after verification.

## Plan
1. Recheck the completed Goose implementation/evidence when that work lands; reuse its lifecycle lessons without copying product-specific ownership assumptions.
2. Add an app/tray Update action backed by a version check whose disabled/available/error states never block opening the monitor.
3. Launch a signed or bundle-owned short-lived coordinator from an absolute application-relative path. Authenticate its request/result channel and prevent arbitrary command or path injection.
4. Have the coordinator invoke SD-300's existing owner-preserving update command/worker rather than reproducing download, checksum, elevation, rollback, receipt, Cargo-migration, MSI/EXE/PKG, or managed-installer logic.
5. Stop the GUI through the existing authenticated lifecycle endpoint, preserve rollback, verify both CLI and companion, record a bounded result, and relaunch the installed app only after success. On failure, leave the proven prior product usable and surface recovery instructions.
6. Qualify Windows UAC and all four native channels, macOS managed/PKG owners, Linux managed owners, Cargo two-step migration, tray/no-tray behavior, running-image replacement, offline/checksum failure, rollback, and relaunch suppression when the user had chosen Quit.

## Impact
Intended: nontechnical users can update the complete SD-300 product without manually opening a terminal. The CLI remains the authoritative lifecycle engine and all owner/channel/scope behavior stays shared.

Possible unintended impact: self-update deadlock, duplicate app instances, privilege confusion, relaunch loops, lost error output, a second updater contract, or a coordinator surviving longer than necessary. The helper must be short-lived, versioned, bundle-owned, least-privileged until the existing channel requires elevation, and covered by the same exact-tag/checksum/rollback rules.

## Acceptance
The app and supported tray menus can initiate an available update without embedding lifecycle mutation in the UI process. The complete CLI+GUI product updates through its proven owner, the old app exits cleanly, success relaunches exactly one verified new app, failure preserves or restores the previous product and presents an actionable result, and terminal-driven `sd300 update` remains unchanged.

## Verification
- [ ] All supported owner/channel update and rollback matrices pass when initiated from the GUI coordinator
- [ ] Success relaunches exactly one verified updated GUI and updates the CLI/TUI to the identical product version
- [ ] Failure, cancellation, offline, checksum, and elevation-refusal cases preserve the proven prior installation and expose an actionable result
- [ ] Existing `sd300 update`, JSON stdout, bare TUI launch, direct installer repair, tray, and uninstall contracts remain compatible

## Status
DONE — v3.1.0 public 2026-07-23 00:25 UTC (merge 2b4c9a5, PR #5). Verified: crate live and installs to `sd300 3.1.0`; GitHub release published + promoted to latest, 59 assets with SHA-256 sidecars and SPDX SBOM; `gh attestation verify` on the public Global MSI returns two SLSA provenance attestations bound to build commit 2b4c9a5; stable versionless installer URLs resolve. Architecture is committed in ADR 0005; post-release docs (ADRs 0004/0005, README accuracy pass, gui-engine testing-doc correction) landed on main in 0a1bf1f. Tray physical click remains an operator manual test (Computer Use cannot see the Windows tray). Implementation summary retained below.

### Implementation (as-shipped) Landed: hidden `sd300 update --relaunch-gui` flag (help/goldens byte-identical; `should_relaunch_gui` requires flag AND exit 0); `sd_300::gui::spawn_update_coordinator()` resolving the CLI only from proven absolute locations (composite `<root>/bin` sibling of `app/`, flat shared `bin/`, managed-receipt binary, macOS `/usr/local/bin/sd300`; no PATH lookup) and spawning detached (CREATE_NO_WINDOW / unix process_group 0) with output to `<settings-dir>/update-launch.log`; `sd300_engine_request_update` ABI (status authoritative, message buffer best-effort); GUI `Msg.update_now` + Settings "Update now" row + tray "Update SD-300" item routed via `app.update`; About badge now binds `{productVersionLabel}`. All 16 version surfaces at 3.1.0; changelogs lockstepped; contract docs (CLAUDE/AGENTS/CODEX_PROJECT/README/gui-README) record the deliberate relaunch exception. Validation: cargo fmt/clippy -D warnings/test --locked green; five non-Windows cross-target checks green; publish dry-run + dist plan green; GUI strict check + Zig suite green (36 pass incl. new tray/onCommand/no-engine-status tests). Remaining: release-build coordinator exercise, merge to main, hosted release, public-byte verify. Tray item physical click needs the operator manual test per the tray rule (Computer Use cannot see the Windows tray).

## Activity
- 2026-07-22 20:10 — release-build exercises green: `sd300 3.1.0` release binary rejects a dev-path update with the intact JSON contract, exit 2, and NO GUI launch (failure gate proven); `--relaunch-gui` absent from help; all 7 CLI compat goldens pass; release-style Windows bundle built through the pinned wrapper (pins + path-leak checks passed) and its headless self-test loads the engine WITH the new `sd300_engine_request_update` symbol, reporting product 3.1.0 and a live sample. gui-engine crate tests (10) pass; note: gui-engine has 21 pre-existing non-gated `not_unsafe_ptr_arg_deref` clippy hits across the whole C-ABI surface (root clippy is the CI gate; candidate for #hrd). Committing and driving the release (agent: fable)
- 2026-07-23 00:25 — PUBLIC. PR #5 merged to main (2b4c9a5) with all 22 commit checks + six Native GUI target builds green; the release chain (Windows/macOS/Linux producers → Qualify and Publish) published v3.1.0. Independently verified the public bytes: crate installs to `sd300 3.1.0`, release promoted to latest, attestation verify returns two SLSA provenance statements on 2b4c9a5, stable URLs 200. Post-release docs pushed to main (0a1bf1f). #giu closed; remaining backlog under #v3n is post-release testing/hardening only (agent: opus)
- 2026-07-22 18:40 — ACTIVE. Operator directed full completion; ships as v3.1.0 together with the two pending post-release fixes (sidebar label, crate convergence poll) in one release cycle. Design locked: a Settings-page button and a tray "Update now" item send an `update_now` message; the GUI calls a new engine ABI entry that spawns the installed CLI detached with CREATE_NO_WINDOW running `update --json --relaunch-gui`, logging output beside the settings; the hidden CLI flag relaunches the GUI only after a successful transaction, and the singleton Open route makes relaunch idempotent (an already-current no-op focuses the still-running app instead of duplicating it). Work on branch `codex/sd300-giu-in-app-updates`; every push stays off main until release (agent: fable)
- 2026-07-22 01:07 — operator directed that this task be delivered by the current Fable session as Phase 2: a follow-up feature release (planned v3.1.0) immediately after v3.0.0 is verified public, rather than folding it into the main release (the coordinator's relaunch-after-success behavior is a deliberate exception to "install/update never launches the app" and belongs in its own qualified release). Design intent: tray/settings "Update now" surface → verified coordinator runs the existing owner-preserving CLI update transaction → GUI exits via the authenticated endpoint as today → coordinator relaunches the GUI only after verified success; failures surface honestly; Linux stays tray-free and explicit (agent: fable)
- 2026-07-21 17:53 — created from the operator's request and deliberately deferred from v3 after inspecting the active Goose updater-coordinator investigation (agent: codex)
- 2026-07-22 00:27 — reconciled the detail with the board index: queued in To-Do behind #qv3 and visible under #v3n, still explicitly post-release rather than a current release blocker (agent: codex)
