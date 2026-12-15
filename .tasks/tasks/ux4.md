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
- [ ] Verify hosted CI, performance and Windows installers before merge.
- [ ] Verify publication, public package integrity and lifecycle checks.

## Status

Local checks passed. Await branch qualification on codex/sd300-terminal-clarity. The operator authorized deployment on 2026-12-14.

## Activity

- 2026-12-14 — Release CLI 55f80e81f3c7 passed normal and ASCII PTY runs plus interactive checks at 80, 119, 120 and 140 columns. The extreme unavailable row initially lost the start of the distinguishing suffix. Splitting the name evenly passed with mixed-width characters, the largest PID and both readings unavailable. Next verify on native hosts. (agent: codex)
- 2026-12-14 — Local format, strict Clippy, 237 root tests, 20 engine tests, release build, six target checks, dist plan, Cargo dry run, version pins, clean and offline SDK restores, distribution checks and Apple Silicon app self-test passed. Zig required the compatible 26.5 SDK framework and include paths and ReleaseFast for AppKit linkage. All 11 build steps and 84 tests passed, two skipped. Strict bindings passed. (agent: codex)

- 2026-12-14 — Started from 40d94ca. The reported controls identify the terminal dashboard. Check both sides of the persistent inspector breakpoint. (agent: codex)
