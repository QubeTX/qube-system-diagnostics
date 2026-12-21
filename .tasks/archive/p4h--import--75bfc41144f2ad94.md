# Task #p4h

Imported from Completed

- [x] **Correct Windows update and installer discovery failures** - Public/local 4.0.1, updater/discovery and website verified; Intel refresh explicitly accepted in ADR 0020; CI HTTP correction merged in #13/f36eeeb (done 2026-09-24) (owner codex) #p4h

TT;DR: Correct silent PowerShell helper exits found while verifying the actual public Windows installation. Preserve immutable 4.0.0 artifacts and the user's working public installation.

## Why

Both Windows PowerShell and PowerShell 7 exit successfully without executing a command when launched detached with null stdin on the operator's machine. The public automatic updater receives empty JSON. Eight direct runtime cases isolate DETACHED_PROCESS from CREATE_NO_WINDOW, independently of Rust capture code and network access.

## Scope

2026-09-24 extension: audit the operator's separate work-PC report of no discoverable GUI and no command after restarting PowerShell. Confirm composite install behavior; repair Windows known-folder discovery, persistent/session PATH checks, custom-prefix consistency and actionable failure output. Endpoint blocking is unconfirmed; this host's public installation is healthy apart from the known updater defect.

Use a hidden console only for PowerShell hosts. Preserve suspended job ownership, bounded output/deadlines/cancellation and detached native monitoring workers. Add real Windows-host regression coverage for file/pipe capture and nonzero command outcomes. Document the separate immutable 3.x updater's ABI-1 check, which rejects the ABI-2 v4 companion and requires the official installer for this major upgrade.

## Plan

Publish the operator-authorized 4.0.1 correction after native and composite qualification. The 2026-09-23 instruction explicitly authorizes push, merge and deployment as an update, followed by installation on the operator's machines. ADR 0018 records the same v4 ceilings for this corrective patch, with original limits restored afterward. Verify the actual public release-check and already-current route; retain old-version recovery instructions. This Windows machine is identified; names of any additional machines have been requested.

## Acceptance

Real PowerShell commands execute with redirected handles, retain output/exit codes, and remain bounded. Native workers retain console-free behavior. Public update checks succeed after any corrective publication. Both frontends and existing install ownership/settings remain intact.

## Verification

- [~] Intel refresh maximum 116.583 ms against 100 ms (waived 2026-09-24 — operator: this observed result is acceptable for 4.0.1; ADR 0020, future improvement #r16)
- [x] Test-only live-request authentication/diagnostics passes the complete hosted Windows job in CI 36059748041; PR #13 merged as f36eeeb
- [x] Website PR #19 deployed as c5827b3 / deployment 6648171772; production browser checks pass at 1440, 390 and 320 pixels

- [x] Windows discovery/PATH fixtures pass on PowerShell 5.1 and 7 without modifying the actual installation or persistent user PATH
- [x] Hosted composite installer matrix qualifies the redirected-discovery/PATH changes (36034296828, d18a4e5)
- [x] Native Linux Bash/fish startup fixtures prove reopened-shell command discovery (19 tests, 36034285985)
- [x] Actual Linux composite archive install proves reopened-shell command discovery before publication (36053995736)

- [x] Reproduce failure on immutable public 4.0.0 and isolate both PowerShell hosts with direct launch-flag comparison
- [x] Root suite: 235 library tests, eight CLI compatibility tests and three worker integration tests pass; child-only/native opt-in fixtures retain documented skips
- [x] Separate engine suite: 17 tests pass; formatting and clippy pass
- [x] Real PowerShell 5.1/7 file and pipe capture, command execution and nonzero exits pass after correction
- [x] Hosted qualification of the correction: native CI 36045921364 and complete Windows lifecycle 36046014017
- [x] Operator authorized the corrective update after the explicit 4.0.1/same-v4-ceilings proposal; ADR 0018 records scope
- [x] Verify public corrected bytes and actual local update route after publication, including byte-identical settings and app discovery

## Status

COMPLETE under the operator-approved release policy. Public/local 4.0.1, actual updater behavior, composite lifecycle and application discovery are verified. ADR 0020 accepts the specific Intel refresh observation; original targets remain in #r16/#r17. The separate CI HTTP rejection is addressed by test-only scoped authentication and diagnostic headers, validated by the complete Windows core job in CI 36059748041 and merged as f36eeeb (PR #13). Website installation guidance is deployed and verified. The routine six-GUI matrix for this CI-only follow-up is still running at closure; this does not claim its overall workflow has finished. No production code, version, tag or installed bytes changed.

## Evidence

| Criterion | Oracle and evidence | Interpretation | Limitation | Status |
| --- | --- | --- | --- | --- |
| Public/local corrective release | docs/qualification/v4/public-release-4.0.1.json; actual installed `sd300 update --json` repeated 2026-09-24 | Published 4.0.1 and current Windows installation work; settings retained | Separate work computer is not accessible | PASS |
| Intel refresh acceptance | ADR 0020; operator's explicit 2026-09-24 statement | Accept the observed 116.583 ms result for 4.0.1 | Original benchmark remains failed; future targets unchanged | WAIVED |
| CI HTTP follow-up | docs/qualification/v4/post-release-ci-403.md; Windows job 107835538990 in CI 36059748041 | Real authenticated request, root tests, both discovery shells, release build and target checks pass | Historical 403 cause lacks headers; no claim the full new GUI matrix has finished | PASS |
| Website install guidance | Website PR #19 / c5827b3; production deployment 6648171772; headless checks of live reports.qubetx.com/sd300 | Nine viewport/platform combinations, exact clipboard commands, native links, keyboard selection, screenshots, no errors or overflow | Browser evidence, not new OS installer qualification | PASS |


## Activity

- 2026-09-24 — codex: close after PR #13 merges as f36eeeb with the corrected Windows live request and full Windows core job passing (36059748041), alongside Linux/macOS root, security and release-plan success. Production website #19/c5827b3 passes all nine viewport/platform combinations. Actual public local update reports current 4.0.1. Record the specific Intel waiver and retain stricter goals in #r16/#r17; the routine six-GUI rerun is still running, without any product change or new release.

- 2026-09-24 — codex: operator accepts the specific Intel refresh result, recorded in ADR 0020. Latest CI failure is separately identified as HTTP 403 through both Windows shells; its missing response headers prevent historical attribution. Test-only Actions authentication and safe numeric-header reporting pass local fixtures and a real anonymous public check. Next oracle: hosted Windows CI; the new website guide also needs production readback.

- 2026-09-24 — codex: publication barrier and complete evidence merged in PR #12 as 430e6c1 after hosted Ubuntu and Release-plan success. Main's same-version Release run 36056348598 skips publication successfully; v4.0.1 still points to ae5a8995. Windows update/install and website work is delivered, but leave this task open for the explicit additional Intel refresh finding rather than silently completing a failed performance criterion. No new product release, tag movement, threshold change or background follow-up is promised.

- 2026-09-24 — codex: production website deployment 6647472298 at 86e0ec9 passes live desktop/mobile install-copy and screenshot-gallery checks, with no page errors or overflow. Retain sanitized public/local/site evidence and all six additional merged-CI reports. Public and local update acceptance is complete; the Intel refresh performance miss remains open and the CI/publication barrier is the remaining release-operations change. No additional product version or policy waiver is inferred.

- 2026-09-24 — codex: public 4.0.1 publishes as ae5a8995 at 20:21:49 UTC after all native installers and the draft Linux lifecycle pass. Independent public verification passes 59 assets, 28 checksums, 26 attestations, six stable routes and crates.io. The real Windows installation is updated through verified public bytes; all 12 installed payload files match, settings are byte-identical, GUI self-test passes, Start/custom icon/saved PATH are verified, and both JSON and text `sd300 update` return already-current success. The additional merged CI 36050405161 fails Intel refresh maximum at 116.583 ms despite passing input/frame p95 and other five targets. That failure arrived just before publication; retain it under #r16, add it to release notes, and close the missing CI/publication dependency with ADR 0019. Nine barrier cases and a live read-only rejection pass. Website PR #18 is merged; production verification remains next.

- 2026-09-24 — codex: 08b7fe5 passes all six native timing/functional/shutdown checks and the complete Windows installer matrix. Input p95 spans 16.107–79.142 ms; maximum ordinary refresh is 80.841 ms. Retain the individual Intel 121.092 ms navigation response and all historical failures. PR #11 merged as ae5a8995 with exact tree equality to the CI merge ref and candidate. Release 36050405168 starts; hold every further main push until publication. Next oracle: exact public release/lifecycle qualification, then public bytes, local same-owner installation and website production checks.

- 2026-09-24 — codex: all six diagnostic reports from 9718301 / CI 36042261345 are retained. Intel confirms the same contributor: its two worst keys take 126–127 ms with about 123 ms of intervening automation publication; GNU ARM64 retains its 500.707 ms p95 failure. The final fix defers only publication, preserving frame numbers/lifecycle callbacks and command progress. Reference-based view walks remove Debug stack overflow without raising stack limits. Local 74 native tests (two skips), 12 report fixtures and strict/distribution checks pass. Next oracle: push this focused fix and compare native results against unchanged limits, including individual delayed inputs that p95 may conceal.

- 2026-09-24 — codex: diagnostic CI 36042261345 identifies automation publication as a concrete contributor: GNU ARM64 input #77 takes 515.014 ms, with 511.663 ms waiting and 504.933 ms in snapshot preparation/I/O. GNU x64 retains an individual 1.103-second wait despite passing p95. Implement one observer-path fix: defer publication while an input frame is requested, retain invalidation and wake publication after completion. Normal product builds have no automation server. Regression tests cover acknowledgment, requested/no-repaint paths and unchanged non-automation behavior; native before/after evidence remains required.

- 2026-09-24 — codex: attribution candidate 9718301 is committed/pushed and running in native CI 36042261345. Local native tests pass 73/75 with two expected skips; 12 report/privacy/policy tests, strict contract and lock/version checks pass. The release-style Windows automation build passes and local interaction is running. Diagnostic stages preserve the full end-to-end metric; no product latency fix or release success is claimed yet. See docs/qualification/v4/latency-4.0.1.md.

- 2026-09-24 — codex: operator requests latency correction before publication. Fast-forwarded the retained evidence into the product branch. Current hypothesis boundary: musl delay occurs outside the measured synchronous frame work; Intel's two slow first-cohort inputs enter Network. Add profiling-only monotonic dispatch/wait/publication splits and bounded numeric latest values, retaining the same end-to-end measure and thresholds. Native CI is the authoritative oracle. Abort this cycle if splits do not distinguish the delay; do not repeat unchanged builds blindly. Original next-version targets remain in #r16.

- 2026-09-24 — codex: final efbab9e CI 36037699515 completes. All root/engine/platform functional, security, packaging-plan and input-completion/shutdown checks pass; Ubuntu shell suite passes 24/24 and macOS 23/24 with only fish skipped. Windows full lifecycle remains proven by 36034296828. Native timing passes Windows, Apple Silicon and GNU x64/ARM64, but Intel input p95 is 104.133 ms and musl wide Technician keyboard p95 is 498.065 ms. Saved six exact-ID reports plus bounded delayed-input evidence: six consecutive musl inputs take 115.605–666.377 ms, each counted once; synchronous frame work stays under 10.488 ms in that cohort. No root cause claimed. Replaced the earlier Mac-only question with an explicit Intel/musl timing-deferral-versus-fix decision. No waiver, publication or local candidate installation assumed. Hold PR #11/#18; save evidence on the separate branch instead of starting a third unchanged GUI run.

- 2026-09-24 — codex: follow-up CI 36037050150 verifies the corrected discovery-suite completion on hosted PowerShell 5.1 and 7. The bounded final Linux review found directory symlinks accepted during backup but rejected during capture, now also affecting custom XDG configuration roots. Record/verify existing link identity, reject new or changed links, and preserve replacement targets during rollback. Five additional native symlink fixtures are prepared; this Windows filesystem rejects creating their links, so native CI is the authoritative oracle. Requested the owner's narrow Mac timing-gate decision with the actual 100.875/130.670 ms measurements; no answer or waiver assumed.

- 2026-09-24 — codex: d18a4e5 Windows composite matrix 36034296828 PASSES in full. CI 36034285985 completes with Windows and all three Linux GUI targets passing, native Linux Bash/fish 19/19 passing, and macOS shell fixtures passing. Preserve Apple Silicon refresh maximum 130.670 ms and Intel input p95 100.875 ms as failed 100 ms gates; both shut down cleanly and retain all functional results. Saved all six reports with exact artifact IDs. Follow-up 9d0adc5 changes only successful test completion reporting and passes the exact GitHub wrapper on both local PowerShell runtimes. Push this correction with evidence for the next native oracle; no threshold or product rendering changes. Website discovery guidance b88992c passes lint/build and desktop/mobile browser checks, held in PR #18 for app publication.

- 2026-09-24 — codex: pushed installer candidate d18a4e5 and started CI 36034285985 plus unpublished Windows matrix 36034296828. Native Ubuntu and macOS shell fixtures pass, including required real fish on Ubuntu. Windows hosted fixtures pass all 33 assertions but GitHub's wrapper propagates the deliberately exercised child exit; reproduced the exact wrapper locally and corrected only test completion status. Product/GUI candidate is unchanged; preserve the running matrix and native timing results before the next push.

- 2026-09-24 — codex: final shell suite passes 18/19 locally, with native fish explicitly skipped on Windows; CI now requires fish on Linux. Corrected the child PATH shortcut so a temporary bin entry cannot suppress persistent setup, without changing the parent environment or explicit opt-outs. Linux composite qualification now opens a fresh Bash session after a real PATH-enabled install. Preparing one combined installer candidate for hosted qualification; earlier performance failures remain recorded and are not waived.

- 2026-09-24 — codex: source audit confirms composite GUI delivery already exists on all supported platforms. This host has a working public GUI shortcut and persistent PATH; the work PC is separate and unavailable. Corrected hard-coded Programs location, missing shortcut readback/current-shell PATH refresh, custom-prefix mismatch, and rollback PATH attribution. Added persistent-PATH verification, explicit custom-icon registration and phase-specific failures. Both real PowerShell hosts pass 33 safe fixtures; root 235 tests, eight CLI tests, three workers, 17 engine tests, clippy, release build and package dry-run pass. The requested delegated Linux audit found additional fresh-Bash/custom-fish startup gaps and repaired them with rollback fixtures. Native installer and startup qualification are next; no WatchGuard cause or public corrective release is claimed.

- 2026-09-23 — codex: musl attempt 2 PASSES (worst input p95 34.714 ms), leaving only GNU x86-64 input timing unresolved. Verified repeat reports by artifact ID 10786419374 (musl) and 10786918994 (GNU); downloading by shared artifact name can return the prior attempt. Both first and repeat results remain saved, and no third blind repeat is scheduled. Publication still awaits the specific gate decision or a demonstrated fix.

- 2026-09-23 — codex: unchanged-candidate GNU repeat reproduces the input failure (875.864 ms wide Technician navigation; 450.717 ms compact navigation; 425.557 ms compact keyboard). Frame p95 stays at or below 18.361 ms, refresh at or below 8.464 ms, expected inputs complete and shutdown is clean. Saved the second report and stopped the retry loop. Requested the gate owner's explicit choice between holding for separate Linux GUI work and shipping this fully qualified Windows updater correction with the Linux failure documented. No exception is assumed and publication remains held; musl's existing repeat continues. Read-only follow-up is checking GTK frame scheduling and automation observation paths without modifying the pinned SDK cache.

- 2026-09-23 — codex: Windows composite qualification 35944422700 PASSED in full, including immutable v2 transitions, legacy rollback/commit and managed completion. Both macOS architectures and Windows/GNU ARM64 native CI pass. First-pass GNU x86-64 input p95 is 117.463 ms; musl has one 198.642 ms navigation cohort, with other input cohorts at or below 31.215 ms, frame p95 at or below 20.374 ms, refresh maximum at or below 6.099 ms and clean shutdown. Both failed reports/logs are retained. Requested one fresh-runner repeat of only these two failed jobs on unchanged d8a6f87 (CI 35944427064 attempt 2). No release or product code change has been made to conceal their verdicts.

- 2026-09-23 — codex: d8a6f87 local release GUI build, strict/native tests and live self-test pass (4.0.1, ABI/schema 2); real GitHub release transport also passes on hosted Windows. CI 35944427064 passes root Windows/macOS/Linux, security, dist plan, Windows GUI and GNU ARM64 GUI. GNU x86-64 retains a 117.463 ms navigation-input p95 failure at compact Technician size; frame work and refresh gates pass with clean shutdown. Saved its report and job log before any retry. Next falsifiable check is one unchanged-candidate fresh-runner repeat after the remaining native jobs finish; do not alter rendering or relax the accepted 100 ms gate. Windows lifecycle 35944422700 has passed initial installs and reached immutable-v2 transitions. Website PR #18 is validated and held for actual publication.

- 2026-09-23 — codex: 4.0.1 passes 235 library tests, eight CLI tests, three real worker tests, 17 engine tests, formatting/clippy, release build, package dry-run, eight resource-policy and eleven interaction-policy fixtures. Live public release transport now returns v4.0.0 correctly. A stale local npm SDK copy failed the reviewed hash guard; restored it through locked npm ci, with no pin or cache edits, and restarted native tests. The preceding 161799b CI passes Windows/GNU/Apple Silicon but retains Intel and musl input-timing failures; preserve reports and use the new exact candidate as the next native oracle rather than changing unrelated rendering.

- 2026-09-23 — codex: operator reports the vague failure directly and authorizes investigate/fix/push/merge/deploy plus local installation. Reproduced public 4.0.0 empty output. The first live test of corrected launch flags exposed a second encoding failure; explicit UTF-8 now passes the real GitHub API. Added bounded fallback/error fixtures, stable companion self-test validation across future private ABI changes and an opt-in real-network Windows CI gate. Source coordinated at unused 4.0.1. Next oracle: current root/engine/GUI tests, six native CI and the composite Windows installer matrix.

- 2026-09-23 — codex: pushed e5b7b08 in PR #11 and dispatched native CI 35938397261. macOS/Linux root and security checks pass; remaining native jobs are running. Website upgrade guidance PR #17 merged as a63b90c, production 6627424406 succeeds, and actual desktop/mobile gallery plus upgrade-copy checks pass. Installed public payload hashes and saved settings remain unchanged; GUI is open on the actual public app. Next: operator decision and completion of hosted checks before any corrective publication.

- 2026-09-23 — codex: public install verification isolated the failure; real PowerShell regression and full root/engine suites pass. Requested explicit approval for a 4.0.1 corrective release with the same v4 ceilings because it changes both the one-release plan and version-scoped exceptions. Next oracle is hosted native CI.
