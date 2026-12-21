# Task #sok

Imported from Completed

- [x] **Retire the two-hour Windows test** - Short checks supersede the old v3 request under ADR 0028. No long-run result is claimed. (ms #v3n) #sok

TT;DR: The operator retired the two-hour Windows Processes test. Use the short performance checks.

## Why
The operator deferred the original check in July. A window close ended the earlier attempt (ADR 0001). ADR 0028 records the later decision to remove long routine tests.

## Plan
Use #r16 for response times and #r17 for CPU and memory. Retain historical evidence here.

## Impact
Release testing stays short. These checks cannot establish long-term stability.

## Acceptance
The active board and release workflow no longer request the long test.

## Verification
- [x] Checked the current release workflow and removed the obsolete task from the backlog.

## Status
Done. Retired by operator request. No endurance pass is claimed.

## Activity

- 2026-12-13 — Reconciled the old v3 task with ADR 0028 and the short tests used in run 49113853957.
- 2026-07-22 01:07 — created by Fable as the operator-directed replacement for the waived pre-release soak gate; assigned to Codex for an overnight run after the v3.0.0 release (agent: fable)
