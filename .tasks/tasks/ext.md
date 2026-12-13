TT;DR: TASK FOR CODEX. After v3.0.0 is public, run the extensive testing and performance sweep that the operator deliberately waived out of the release under the functional-bar directive, and feed anything found into patch releases.

## Why
Operator direction (2026-07-22): ship v3.0.0 at the "loads, works, functions" bar and do touch-ups and performance updates afterward. Every heavy gate that was waived with a dated reason lands here so nothing is silently dropped.

## Plan
1. Exhaustive GUI automation coverage: every section, both audience modes, keyboard paths, scaling, exports, and unavailable/denied/unsupported states. Use Computer Use for GUI acceptance freely EXCEPT tray interactions — tray behavior gets programmatic dispatch plus a manual operator check (Computer Use cannot see the Windows tray; see the post-mortem).
2. Published-v2 binary PTY replay on hosted targets (the waived `nsp` item).
3. Physical interaction regression sweep on released bytes: scroll granularity per wheel notch, warmed-state scroll smoothness, minimize/restore freshness, tray-toggle close semantics, singleton focus.
4. Verify foreground and hidden performance on released bytes without observers. Follow ADR 0028, including 15 seconds to start and 45 seconds to measure the Mac and Windows apps.
5. Varied-load performance regression checks (background load, many processes/connections, driver scans during interaction) and memory-growth verification.
6. Attach response times to #r16 and CPU and memory results to #r17.

## Impact
Converts the release-day waivers back into proven evidence and drives the first patch releases.

## Acceptance
Every waiver recorded in `gux`/`nsp` verification on 2026-07-22 is either re-proven on released bytes or has a filed defect driving a patch release.

## Verification
- [ ] Exhaustive automation coverage complete with archived evidence
- [ ] PTY replay green on hosted targets
- [ ] Physical interaction sweep clean or defects filed
- [ ] Formal foreground/hidden budgets re-proven on released bytes
- [ ] Varied-load and memory-growth checks clean or defects filed

## Status
Backlog. Blocked on #qv3. Context: the waivers live in `.tasks/tasks/gux.md` and `.tasks/tasks/nsp.md` (dated 2026-07-22), ADRs 0001-0003 in `docs/adr/`, and the Codex post-mortem in `docs/agents/`.

## Activity

- 2026-12-13 — Replaced the old performance durations with ADR 0028. Kept the remaining functional and physical checks open.

- 2026-09-29 - codex: 4.1.0 published and installed Windows overview verified at default size with live readings and Disk navigation. Physical 200% and full resource evidence remain explicitly deferred under ADR 0025; do not conflate release acceptance with those checks passing.

- 2026-09-29 — codex: ADR 0025 defers physical 200% overview display inspection and remaining full resource evidence for exactly 4.1.0. Codex owns follow-up; retain actual default/150% native Windows proof separately from reference raster tests.
- 2026-07-22 05:20 — created at operator request as the consolidated home for all functional-bar testing waivers plus performance regression work; assigned to Codex post-release (agent: fable)
