## Storage browser and reading details

Keep Analyze space directly accessible from Disk. Home and parent navigation only
browse. Recursive scanning requires an explicit request. Keep paths and results out
of reports and settings. Pass row identities to the worker controller, never command
paths from the UI. On Mac, retain the in-dashboard inspector and distinguish export
menus from mixed section menus. Exercise both chart scopes and the AppKit controls.

## Terminal updates

Keep the product name on the first and last lines of `sd300 update` and `sd300 --update`. Use the ND-300 progress and completion style. Preserve actionable diagnostics and keep terminal styling out of `update --json` and the desktop coordinator.

## Native macOS frontend

The Mac window, sidebar, readings table and menu-bar item live in `gui-macos/`.
Its AppKit preferences and window use the same Rust engine ABI as the
Windows and Linux Native SDK views. Build through `scripts/build-native-gui.sh`
on each architecture. Update Mac projections and verify the real AppKit controls
when a shared reading changes. ADR 0026 records this platform decision.

## v4 implementation contract (2026-09-23)

The accepted v4 plan governs the collection, terminal and compatibility contracts below.
`presentation.rs` prepares inventory sorting, filtering, identity selection and inspection;
`ui/dashboard.rs` renders only visible rows. `Monitor` owns independent bounded lanes in
both frontends. Space freezes terminal presentation while collection continues; `/`,
Enter, page navigation and optional mouse are additive. GUI and TUI settings are separate
namespaces. Histories use capture timestamps and preserve missing time buckets. See
[ADR 0006](docs/adr/0006-v4-sampling-and-terminal-contract.md) and
[ADR 0007](docs/adr/0007-adaptive-presentation-and-time-buckets.md).
Every candidate remains unpublished until its accepted gates pass. ADRs 0016/0017
record the original v4 performance decision; ADR 0018 extends those same ceilings
to the operator-authorized 4.0.1 updater correction. ADR 0020 records acceptance
of the specific observed 116.583 ms Intel refresh for 4.0.1 only. All original goals remain in
[Next-version targets](docs/next-version-targets.md) and automatically apply after 4.0.1; track responsiveness in #r16 and resources in #r17.

# SD-300 / SD300 Project Context

## TL;DR

SD-300 is a cross-platform diagnostics product with two first-class frontends:
the established Rust/Ratatui CLI/TUI and an additive Vercel Native SDK desktop
monitor. The binary is `sd300`; the crates.io package is `tr300-tui`; the GUI
loads a bundle-relative Rust `cdylib` that reuses the same collectors without
sharing the TUI process or event loop.

SD-300 4.0.0 combines trustworthy sampling, responsive independent frontends,
expanded providers and optional diagnostics. Release completion requires preserved
v2.0.6 CLI and lifecycle compatibility, the complete
composite installer/update/uninstall lifecycle, performance gates, and native or
hosted evidence for all six release targets. Do not describe local builds as
proof that the public release or another operating system has passed.

## Compatibility contract

- Managed Windows installation uses the configured Programs known folder, verifies
  the GUI shortcut/icon and saved user PATH, and refreshes only the installing
  PowerShell process. Honor PATH opt-outs and preserve unrelated PATH entries.
  Backup, child destination and rollback must agree for custom install prefixes.
  Uninstall resolves the same known folder; errors name the failed installation step.

- Bare `sd300` opens the User/Technician chooser. Preserve the mode flags,
  nine section shortcuts, lifecycle commands, schema-1 JSON default, exit
  contracts and terminal restoration. ADRs 0006/0007 describe the intentional
  adaptive dashboard, filtering, inspection, pause-view and scheduler changes.
- `sd300 gui` is additive. It launches or focuses an installed GUI and gives an
  install/update repair instruction when the companion is absent. Install and
  update never launch the app, except the v3.1.0 GUI-initiated coordinator:
  `update --json --relaunch-gui` relaunches the monitor only after a
  successful transaction; installs, terminal updates, and failures never do.
- Managed/native owners install CLI+GUI as one product and preserve their
  existing scope, path, PATH, receipt, owner, and update route. Proven-owner
  uninstall additionally removes the GUI, engine, integrations, startup entry,
  private data, staging, and rollback state while preserving ambiguous paths
  and user exports.
- Existing Cargo v2 users update twice. The first update uses Cargo to install
  the v3 CLI; the second same-version update performs the intentional
  transactional managed CLI+GUI takeover. Later operations use that managed
  owner. This is the only planned ownership exception.
- GUI/TUI feature parity is a release invariant. New hardware fields,
  collectors, availability states, warnings, capabilities, provenance,
  redaction, and shared configuration must reach both applicable frontends in
  the same product update.

## Current candidate architecture

- Primary command paths:
  - `sd300` opens interactive mode selection.
  - `sd300 --user` and `sd300 --tech` open the existing TUI modes directly.
  - `sd300 gui` launches or focuses the native app.
  - `sd300 update` and legacy `sd300 --update` run before terminal setup.
  - `sd300 install` makes the preferred managed composite channel authoritative.
  - `sd300 uninstall` delegates to the proven owner for complete product cleanup.
  - `sd300 snapshot --json` and `sd300 capabilities --json` expose redacted
    automation contracts.
- Each frontend creates an independent `Monitor`. The TUI draws immediately
  and polls completed samples alongside input. CPU/memory/process work stays in
  the fast lane; potentially blocking native/helper probes use bounded owned
  CLI worker processes. Cadences remain one second for fast/activity, three
  for connections, five for slow, fifteen for diagnostics, sixty for health,
  and five minutes for static/driver inventory. Overdue ticks are skipped.
- The GUI engine owns its separate snapshot on a Rust thread with a Condvar
  wake. Versioned latest-only projections and sequence-driven finite histories
  prevent renderer delays from creating an unbounded queue. Every worker is
  cancelled and joined before the engine library unloads.
- The Native SDK app is declarative `app.native` plus Zig `Model`/tagged
  `Msg`/`update` logic. It contains no application WebView or JavaScript runtime.
  It loads `sd300_engine.dll`, `libsd300_engine.dylib`, or
  `libsd300_engine.so` only from an absolute bundle-relative path and rejects
  ABI, schema, version, product, or target mismatches before collection.
- Settings are a versioned document with `shared`, `tui` and `gui` namespaces. Shared
  helper choices and terminal preferences are explicit; GUI
  mode/unit, geometry, chart density, navigation, tray, close behavior,
  launch-at-login, and reduced motion cannot change TUI startup or session
  defaults.
- Tray and launch-at-login are independent. The GUI tray defaults on while
  launch-at-login defaults off; the TUI never creates a tray. Windows/macOS use
  one GUI process with Open/Quit, a bounded live tooltip, and configurable
  close-to-tray behavior that defaults on. Native SDK 0.5.4 has no suitable
  Linux tray, so Linux exits on close and never autostarts into an unreachable
  hidden state.
- Keyboard navigation, visible focus, text chart equivalents, reduced motion,
  and the deterministic semantic tree apply on every target. Native SDK 0.5.4
  bridges retained canvas controls into the system accessibility tree only on
  macOS; Windows and Linux expose the named canvas rather than its children, so
  the unchanged TUI is the documented system-screen-reader path there.

## Distribution and release gates

The exact six-target contract is:

| Platform | Rust target | Composite release requirement |
|----------|-------------|--------------------------|
| Windows x86_64 | `x86_64-pc-windows-msvc` | CLI/TUI, GUI, engine, managed wrapper, Global/Corporate MSI+EXE |
| macOS x86_64 | `x86_64-apple-darwin` | CLI/TUI and GUI in the signed/notarized universal PKG |
| macOS ARM64 | `aarch64-apple-darwin` | CLI/TUI and GUI in the signed/notarized universal PKG |
| Linux GNU x86_64 | `x86_64-unknown-linux-gnu` | CLI/TUI, GUI, private runtime, managed lifecycle |
| Linux GNU ARM64 | `aarch64-unknown-linux-gnu` | CLI/TUI, GUI, private runtime, managed lifecycle |
| Linux musl x86_64 | `x86_64-unknown-linux-musl` | CLI/TUI, GUI, private runtime, managed lifecycle |

x86_64 covers Intel and AMD. Windows ARM64 and Linux musl ARM64 are not part of
this established release matrix and must not be implied by shorthand such as
“all ARM platforms.”

Native SDK is locked to `@native-sdk/cli` 0.5.4 and Zig to 0.16.0 through
`gui/toolchain-lock.json`, `gui/package-lock.json`, and `gui/build.zig.zon`.
Those records pin immutable package URLs, npm integrity/content hashes, per-host
Zig SHA-256 values, and the reviewed renderer patch. Distribution builds must
work without a global Native SDK, local checkout, user-profile `.path`
dependency, or customer-side toolchain.

The unpublished draft must pass existing CLI/TUI golden and lifecycle
compatibility, GUI strict/self-tests, target/ABI checks, running-app handoff,
same-version repair, rollback, Cargo two-update migration, complete uninstall,
application discovery, Linux private-runtime isolation, path-leak scans, and
native matrices before either crates.io publication or `latest` promotion.
The publisher additionally waits for the newest exact-candidate push/manual CI
run to pass; installer completion cannot outrun a late CI failure (ADR 0019).
Implementation remains on a `codex/` feature branch until the composite Windows
MSI has been built and exercised; compiling its inputs alone is not sufficient.

Use 45 seconds per terminal, visible app and hidden app measurement.
From 4.2.1, Windows and Mac app and terminal checks allow 15 seconds
for startup. Mac reports also show CPU and peak memory from launch.
Linux measures from launch. Release limits are 3% of one
logical core in the foreground, 2% hidden, 152 MiB peak RSS and 302 MiB
private memory or physical footprint. Drawing p95 is limited to 18.7 ms,
input p95 to 52 ms and the longest ordinary refresh to 102 ms. From
4.2.1, local Mac page changes use input p95 and a 102 ms maximum per response.
The Mac drawing limit applies to live updates. Keep original goals and
results in reports. See ADRs 0027 through 0030.
[ADR 0032](docs/adr/0032-hosted-mac-window-samples.md) covers
GitHub-hosted Macs only. In each window, require 80% of clicks and
shortcuts within 52 ms, 80% of live draws within 18.7 ms and 95% of
all 170 responses within 102 ms. Check each page and mode, allow at most
one action over 250 ms and reject any over 500 ms. Report ADR 0031 too.
One-second data collection remains live, and a visible GUI must present
fast-topic samples at least once per second after renderer optimization;
hidden/tray mode may coalesce to its required summaries. Presentation consumes
bounded sequence changes instead of accumulating renderer work.

Every qualified release subject receives a SHA-256 sidecar, SPDX SBOM coverage,
and GitHub build/SBOM provenance. Public assets are verified with
`gh attestation verify <asset> -R QubeTX/qube-system-diagnostics` and against
their exact public digest. Attestation does not create a Windows “Verified
publisher” identity or remove SmartScreen risk.

## GUI product identity

The app uses the Warm Carbon direction: near-black and charcoal depth, restrained
orange/amber energy, a subtle background gradient and fading grid, and existing
green/amber/red status semantics. It deliberately avoids generic purple-gradient,
blur-heavy, cursor, and continuous-background effects.

Makira serves headings and prominent numerals; Gail Rock serves body text,
navigation and controls. IBM Plex Mono serves compact technical labels and small
measurements. Fonts are bundled only with retained evidence that their licenses
permit application embedding; do not silently replace the typography or assume
that possession of a font file proves redistribution rights.

## Goals

- Preserve the mature CLI/TUI as an unchanged, high-quality terminal product.
- Make the app/tray feel like one predictable desktop utility while keeping it
  dormant unless explicitly launched or enabled at login.
- Prefer read-only, bounded platform probes that degrade to explicit
  unavailable/unsupported/permission-denied states instead of blocking,
  crashing, or manufacturing zero telemetry.
- Share collector and hardware-data improvements automatically across the TUI,
  GUI, snapshots, and capabilities exports.
- Keep dense professional detail available through sensible hierarchy and
  progressive disclosure without reducing the utility for new users.
- Make complete lifecycle, performance, supply-chain provenance, and exact
  public-byte evidence release requirements rather than post-release cleanup.

## Source map

```text
.
├── .github/workflows
│   ├── release.yml               # base cargo-dist draft and stable routers
│   ├── windows-installers.yml    # Windows GUI + MSI/EXE qualification
│   ├── macos-installer.yml       # universal app/PKG signing qualification
│   ├── linux-native-gui.yml      # GNU/musl GUI and private runtime builds
│   └── release-qualify.yml       # aggregate, SBOM, attest, publish gates
├── .tasks/                       # tracked milestone, tasks, and evidence
├── gui/
│   ├── src/app.native            # declarative native view
│   ├── src/main.zig              # model, messages, effects, histories
│   ├── assets/                   # icons, notices, retained license evidence
│   ├── src/fonts/                # embedded application font binaries
│   ├── platform/linux/           # Linux-specific app manifest
│   ├── patches/                  # reviewed pinned-SDK patches
│   └── toolchain-lock.json       # Native SDK/Zig distribution lock
├── gui-engine/                   # Rust cdylib and C ABI
├── scripts/                      # reproducible build/package/verification tools
├── src/
│   ├── app.rs                    # unchanged TUI state/event loop
│   ├── collectors/               # shared typed platform collectors
│   ├── gui.rs                    # CLI-to-GUI launch/focus and local IPC
│   ├── migrate.rs                # bounded ownership migration
│   ├── update.rs                 # proven-owner lifecycle
│   └── ui/                       # existing Ratatui rendering
├── tests/                        # CLI/TUI compatibility contracts
├── wix/ and wix-corporate/       # Windows native packaging
├── inno/                         # Windows EXE packaging
├── Cargo.toml and Cargo.lock
└── README.md, AGENTS.md, CLAUDE.md, CHANGELOG.md
```


V4 optional setup contract: `sd300 tools nd300` is read-only; installation requires
`--install --accept` or the separate frontend confirmation. Official archives are
pinned for all six targets. Preserve existing ND-300 owners, leave its standalone
directory outside SD-300 uninstall ownership, and never infer diagnostic or M-Lab
consent from setup. Shared provider paths survive older GUI settings writes.
