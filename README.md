# SD-300 System Diagnostic

Cross-platform system diagnostics with an established Rust/Ratatui CLI/TUI and
an additive native desktop monitor. Part of the **QubeTX 300 Series** alongside
[TR-300](https://github.com/QubeTX/qube-machine-report) (Machine Report) and
ND-300 (Network Diagnostic).

SD-300 4.0.0 adds timestamped measurements, bounded background collection,
an adaptive terminal dashboard, a refined native GUI with Makira and Gail Rock,
and optional ND-300 diagnostics. Windows, macOS and Linux share the same Rust
collector core. Managed installers include the terminal tool and a clickable
app with the SD-300 icon. See the [qualification record](docs/qualification/v4/README.md)
for measured results, platform limitations and release-specific decisions.

## Analyze space

Choose **Disk → Analyze space**. The desktop browser opens your home folder without
scanning its contents recursively. Choose **Local** for a drive or **Network** for a
connected share. Open a folder, then choose **Scan folder** to count its contents.

On Mac, double-click a folder or press Return to open it. Use the up arrow button or
⌘↑ for its parent, a breadcrumb to jump several levels, and Back to restore a previous
view. The **Volume** chart shows percentages of total storage. **Folder** zooms into
the scan or the filtered matches. Small scans start in Folder view. Select a chart
segment to locate its row. **Show in Finder** reveals a selected file or folder.
Windows offers **Show in Explorer** and Linux opens the containing folder.

After scanning, filter by file type to include matching files inside subfolders.
Types are based on filename extensions. The name filter applies to the direct entries
listed here. Windows and Linux bars show each entry’s share of the full scan.
The volume percentage is only shown with known capacity and allocation.

In the terminal press **4**, then **D**. **A** opens the separate privileged drive check.

| Terminal key | Action |
| --- | --- |
| H / U | Open Home or go to the parent folder |
| T / F | Cycle file types after scanning or reveal the selected item in the file manager |
| L / N | Show local drives or connected network storage |
| ↑ / ↓, PgUp / PgDn | Select or page through results |
| Enter | Open the selected folder without starting a recursive scan |
| P | Show the full path, selected item and skipped counts |
| S / X / R | Scan this folder, cancel, or retry from the beginning |
| / | Filter the listed names. Press Enter to finish editing |
| Backspace / Esc | Restore the previous view or close the analyzer |

The analyzer reads metadata and never deletes files. It uses existing OS connections and permissions.
It skips nested mounts, links, detected online-only placeholders and inaccessible items.
Hard links count once per scan. On a share with missing or ambiguous allocation information,
the **entire list** switches to file size. Shared blocks and snapshots can make the sum
different from the space that deleting files would free.

A stalled read times out after 15 seconds without progress. Reconnect a lost share in the OS first.
Choose the location again if its identity changed. Incomplete and canceled counts are partial.
Up to 1,024 direct entries appear in a completed list. Totals include unlisted files.
The last 16 views are cached in memory. Closing the analyzer clears the session.
Names and paths stay out of diagnostic reports. See the [measurements and limitations](docs/storage-and-readers.md).

## Monitoring and inspection

The monitoring dashboard adapts to an 80×24 terminal and expands into aligned charts,
tables and an inspector on wider terminals. All nine sections work in User and Technician
modes. `/` filters the full inventory, arrows or j/k select rows, PgUp/PgDn move a page,
and Enter opens details. Space freezes the view while monitoring continues; press it again
to show the newest capture. F explains findings and their evidence. Process sorts remain
c (CPU), M (memory), p (PID), n (name), with s reversing direction. Esc closes transient
panels or clears a filter before quitting. Charts preserve unobserved intervals as gaps.

User Mode leads with a status and a suggested next step. The Overview keeps important
findings visible while you filter the list. On Processes, a shortened name shows both
ends. Search still matches the full name. Press Enter to read it in the inspector.
The **[FOCUSED]** label means the scroll keys now move through the details.
Enter or Esc returns to the list. Technician Mode keeps sample timing in the header.

Optional terminal preferences live in the settings document's independent `tui` object:
`mouse_enabled` (false), `reduced_motion` (true), `ascii` (false), `no_color` (false).
`NO_COLOR`, `SD300_ASCII`, and `TERM=dumb` are also honored. GUI preferences do not change
these defaults. Mouse wheel and row/tab clicks supplement complete keyboard navigation.
Technician inspection exposes units, availability, source, identity and capture age.

JSON exports retain schema 1 by default. Request `snapshot --json --schema-version 2`
or `capabilities --json --schema-version 2` for nullable readings, sample metadata and
shared findings. In a live TUI session, E opens the export panel; E there saves the
redacted snapshot and C saves capabilities. Reports include completed companion and
privileged-read results, preserve capture times, and never replace existing files.
A paused view exports its frozen samples. The GUI uses the same private report writer.
Unavailable or stale measurements remain explicit in both frontends.

## Install

The managed channel is recommended on every platform. Installer filenames
and public commands are stable and always resolve the latest qualified release.
Since v3.0.0, managed wrappers and native installers install the CLI/TUI and
desktop app as one product. Ordinary installation and update never launch the
GUI automatically; the one exception is the app's own "Update now" action,
which reopens the monitor only after a successful update (see
[Install, Update, and Uninstall Semantics](#install-update-and-uninstall-semantics)).

### Windows (recommended)

```powershell
irm https://github.com/QubeTX/qube-system-diagnostics/releases/latest/download/sd300-cli-installer.ps1 | iex
```

This installs both the terminal tools and the desktop app. Open **Start > SD-300**
or run `sd300 gui`; installation does not open the app automatically. The managed
app files live under `%LOCALAPPDATA%\Programs\SD-300`, and the shortcut uses the
current user's Windows Programs folder, including folder redirection.

The 4.0.1 installer verifies the saved user PATH and refreshes the PowerShell
process running it before reporting complete success. An explicit `-NoModifyPath`
or no-modify environment setting is honored and reported. Other running terminal
apps can retain their old environment; close the entire terminal app and reopen
it. PowerShell and Command Prompt use the same Windows PATH settings, and command
names are case-insensitive. If a fresh shell still cannot find `sd300`, retain the
installer's error and failed step. On a managed work device, IT can check blocked
execution or quarantine events; a missing command alone does not prove endpoint
security blocked it. Do not disable security controls to install SD-300.

### macOS and Linux (recommended)

```sh
curl --proto '=https' --tlsv1.2 -LsSf https://github.com/QubeTX/qube-system-diagnostics/releases/latest/download/sd300-cli-installer.sh | sh
```

On macOS, the managed shell installer places **SD-300.app** in `~/Applications`;
the native PKG uses `/Applications`. On Linux, it adds **SD-300** to the user's
desktop application menu using an XDG desktop entry and the bundled custom icon.
Both include the CLI/TUI; a graphical desktop is needed to display the GUI.
The 4.0.1 wrapper also covers a missing Bash `.bashrc` and fish configuration
under `XDG_CONFIG_HOME`, while honoring `--no-modify-path`. Since a piped `sh`
installer cannot change the calling terminal's environment, open a new shell
after installation or follow its printed source command. Custom CLI prefixes
use `SD300_INSTALL_DIR` or `TR300_TUI_INSTALL_DIR` consistently for installation,
verification and rollback; the managed wrapper requires its ownership receipt.

### Native installer options

- Windows Global MSI: `sd300-windows-x64-global.msi`
- Windows Corporate MSI (per-user, no admin): `sd300-windows-x64-corporate.msi`
- Windows Global EXE: `sd300-windows-x64-global.exe`
- Windows Corporate EXE (per-user, no admin): `sd300-windows-x64-corporate.exe`
- macOS universal signed package: `sd300-macos-universal.pkg`

Download them from the [latest release](https://github.com/QubeTX/qube-system-diagnostics/releases/latest). Global Windows installers use `%ProgramFiles%`; Corporate installers use `%LocalAppData%\Programs` and do not require elevation.

MSI, EXE and PKG are installation formats, not GUI-only editions: these packages
also install the CLI/TUI. SD-300's macOS native installer is a PKG; a DMG, used by
some other apps, is a disk image rather than an installation format by itself.

### Upgrading an existing installation to v4

For a **3.x-to-4 upgrade**, run the current official installer in the same
format as the existing installation. Managed users can repeat the matching
PowerShell/shell command above; Windows native users should keep the same
MSI/EXE and Global/Corporate edition, and macOS PKG users should use the current
PKG. There is no need to uninstall first. The immutable 3.1.3 updater rejects
the v4 GUI's ABI/schema change and can restore the previous CLI; running the
official installer directly completes the composite upgrade.

**Known Windows 4.0.0 issue:** automatic update checks can receive empty output
from a silently exiting PowerShell helper. The official managed installer and
native installer downloads remain the recovery route. The 4.0.1 correction restores update checks, uses explicit UTF-8 and provides
actionable failures. Use the official installer once to acquire it; the old
4.0.0 executable cannot repair its own release check. Check
the [current release notes](https://github.com/QubeTX/qube-system-diagnostics/releases/latest)
for its publication status.

### Cargo (advanced/unmanaged)

```sh
cargo install tr300-tui
```

Published releases are available as the `tr300-tui` crate and still install the
lowercase `sd300` command. Raw Cargo has no post-install ownership hook, so it is
the advanced unmanaged CLI-only channel. Use the recommended managed wrapper
when you want the complete CLI+GUI product, verified receipts, cross-method
takeover, and deterministic uninstall.

Existing Cargo-owned v2 installations have an intentional two-step transition:

1. The first `sd300 update` uses the existing Cargo route to install the v3 CLI.
2. Run `sd300 update` again at the same version. The v3 CLI installs the complete
   managed CLI+GUI product and transactionally transfers ownership from Cargo.

After that takeover, future updates and uninstall use the managed channel. An
already complete managed installation remains a normal same-version no-op.

After installation, the command surface is always `sd300`:

```sh
sd300
sd300 --user
sd300 --tech
sd300 gui
sd300 update
sd300 --update
sd300 install
sd300 uninstall
sd300 snapshot --json
sd300 capabilities --json
```

### From Source

```sh
git clone https://github.com/QubeTX/qube-system-diagnostics.git
cd qube-system-diagnostics
cargo build --release
```

The binary will be at `target/release/sd300` (or `sd300.exe` on Windows).
Source builds produce the CLI/TUI only unless the separately pinned GUI build
and packaging pipeline is also run.

## Product Surfaces

- Bare `sd300` still opens the existing User/Technician chooser. The v3 GUI does
  not replace, wrap, or auto-launch from the terminal experience.
- `sd300 gui` launches or focuses the installed desktop app. If its companion is
  missing or corrupt, the command reports how to repair it with `sd300 install`
  or `sd300 update`; it does not fall back to a different UI silently.
- The GUI and TUI use the same Rust collectors, typed observations,
  capabilities, warning rules, provenance, and redaction. Frontend-specific
  rendering and runtime state remain isolated, and feature parity is a release
  invariant.
- The GUI exposes richer visual history, tables, details, and GUI-only
  preferences without changing any TUI startup choice, default, keybinding, or
  refresh cadence.
- Its Warm Carbon visual system uses black/charcoal depth, restrained orange
  energy, a subtle fading grid, Makira for headings and major numerals,
  Gail Rock for body copy and controls, and IBM Plex Mono for compact technical text.

## Features

SD-300 provides two diagnostic modes designed for different audiences:

**User Mode** presents system health in plain language with color-coded status indicators. Unsupported or unavailable telemetry remains explicit instead of being converted into a positive health claim.

**Technician Mode** exposes raw data: per-core CPU utilization, memory-module topology, driver versions and dates, network interface tables, and real-time sparkline graphs.

### Diagnostic Sections

Navigate between 9 sections using number keys:

| # | Section | User Mode | Technician Mode |
|---|---------|-----------|-----------------|
| 1 | **Overview** | Resource cards in the app and a system dashboard in the terminal | Identity, resource readings, top processes and findings |
| 2 | **CPU** | Load status, sparkline | Per-core bars, frequency, process table |
| 3 | **Memory** | Usage summary, top consumers | RAM/Swap sparklines, process table |
| 4 | **Disk** | Drive health, space usage | Mount table, filesystem details |
| 5 | **GPU** | Card status, utilization | VRAM, driver, utilization sparkline |
| 6 | **Network** | Connection status, speed | Interface table, throughput sparklines |
| 7 | **Processes** | Running apps in plain language | Sortable process table with scroll |
| 8 | **Thermals** | Temperature, fans, battery | Sensor table, fan RPM, battery details |
| 9 | **Drivers** | Device health overview | Driver versions, dates, service status |

Mac Overview fits up to eight cards in two rows on a wide window. Select a card
to inspect storage, network traffic, cooling or another reading. The activity
chart compares CPU and memory use. Only readings the Mac reports appear.

### Live Updates

- **Fast metrics** (CPU, memory, network, processes): every 1 second
- **Slow metrics** (disk, GPU, thermals): every 5 seconds
- **Connections**: every 3 seconds
- **Connectivity**: background refresh every 15 seconds
- **Disk health**: background refresh every 60 seconds
- **Drivers**: background startup scan and on demand (press `r`)

## Usage

```
sd300                    # Interactive mode selection
sd300 --user             # Launch directly into User Mode
sd300 --tech             # Launch directly into Technician Mode
sd300 gui                # Launch or focus the installed desktop monitor
sd300 update             # Check for and install the latest release
sd300 --update           # Legacy update flag
sd300 install            # Deliberate preferred managed install
sd300 uninstall          # Remove the product through its proven owner
sd300 snapshot --json    # Redacted noninteractive diagnostic snapshot
sd300 capabilities --json # Capability/provenance matrix
sd300 --help             # Show help
sd300 --version          # Show version
```

Updates can also be started from the desktop app itself: the Settings page's
"Update now" button and the tray's "Update SD-300" item run this same `sd300
update` transaction through a detached coordinator and reopen the app when it
succeeds.

## Install, Update, and Uninstall Semantics

The first and last lines of a terminal update name SD-300 so you can follow several updates in sequence. The updater shows the version change, installation method and final result. Check any repair or restart instructions. Use `sd300 update --json` for a single machine-readable result.

`sd300 update` proves the running binary's owner before changing anything, then
installs the latest release through that same channel: managed PowerShell,
managed shell, Cargo, Global/Corporate MSI, Global/Corporate EXE, or macOS PKG.
Ambiguous ownership fails before mutation. Native downloads and wrappers are
staged privately and verified against SHA-256 sidecars, including the exact-tag
cargo-dist payload used inside each managed wrapper. On Windows, updates rename
the running image to one tightly bounded rollback sibling before replacement;
Global MSI/EXE channels use one elevated same-channel worker so Restart Manager
cannot terminate the reporting parent or strand an unverified update. In v3,
the selected artifact is composite: CLI and GUI payloads are verified before
mutation, the running GUI is asked to quit, both components are verified after
installation, and failure restores the prior CLI+GUI state together. A missing
GUI at the current version is a repair; a complete installation is still a
no-op. The GUI never opens as a side effect of install or update, with one
deliberate exception: an update started from the app's own Settings page or
tray menu runs this same CLI transaction through a detached coordinator and
reopens the monitor only after the transaction succeeds. An already-current
product keeps the running app open, and a failed update never launches it.

If both Cargo and a managed receipt claim the same binary, the newer structured
ownership record wins. Equal timestamps or contradictory evidence fail closed
and direct the user to run a fresh official installer. JSON lifecycle responses
always include `recovery_url` and `requires_user_action` so automation can
distinguish a completed transaction from a safe handoff to the user.

`sd300 install` deliberately runs the preferred managed installer. A fresh
official install is authoritative even when it is the same or an older version:
it removes only recognized prior SD-300 ownership after the replacement is
verified, and rolls back on failure. Direct native installers apply the same
policy within their scope and stop before mutation if an opposite Windows scope
is registered. `sd300 uninstall` delegates to the proven owner and removes the
owned CLI, GUI, engine, integration, launch-at-login entry, receipt or native
registration, installer marker, SD-300-only PATH entry, and private application
data. It preserves ambiguous paths, unrelated Cargo/Rust tooling, shared PATH
entries, and user-exported reports.
Windows native uninstall first retires the running image so MSI/EXE cleanup
cannot terminate the command before it reports the final result.

The legacy `sd300 --update` flag remains supported. Immutable 1.4.x fallback
filenames remain as compatibility routers so existing clients can cross the v2
cutover while preserving exact MSI/EXE/PKG ownership when it can be proven.

## GUI Settings, Tray, and Startup

The versioned settings document separates `shared`, `tui` and `gui` namespaces.
Verified optional-helper paths are deliberately shared; terminal presentation
preferences belong under `tui`. GUI mode, temperature unit, window geometry,
chart density, navigation, tray, close behavior, launch-at-login, and reduced motion remain in
`gui`. In particular, GUI choices never change the TUI chooser, sort defaults,
temperature default, or session behavior.

Settings live at `%APPDATA%\SD-300\settings.json` on Windows,
`~/Library/Application Support/SD-300/settings.json` on macOS, and
`${XDG_CONFIG_HOME:-~/.config}/sd300/settings.json` on Linux.

Tray and launch-at-login are independent. The GUI tray defaults on; startup
defaults off. On Windows and macOS, closing the window keeps the tray and
monitoring engine alive by default, Open restores the singleton window, Quit
terminates the GUI, and the tray tooltip carries a bounded live CPU, memory,
GPU, storage, and disk-health summary. The GUI setting “Keep monitoring after
closing the window” can make X quit the GUI and tray instead. Turning the tray
off applies on the next GUI launch. Bare `sd300`, `--user`, and `--tech` remain
tray-free because the TUI never starts the GUI process. Native SDK 0.5.4 does
not provide the required Linux tray, so Linux closes normally and
launch-at-login must open a visible window rather than leave an undiscoverable
background process.

The GUI provides keyboard navigation, visible focus, text equivalents for
charts, reduced motion, and an internally audited semantic tree on every target.
On Mac, use the native sidebar or Command–1 through Command–9 to change sections.
Command–F focuses the reading filter. Open Inspector for a reading's details.
The Thermals page shows the temperatures supplied by your hardware and fan
speed as a percentage when the fan reports its maximum, with RPM in Inspector.
Windows and Linux expose the named application canvas to system screen readers.
Their terminal interface supports navigation through individual readings.

## Keybindings

| Key | Action |
|-----|--------|
| `1`-`9` | Switch to section |
| `q` / `Esc` | Quit |
| `Ctrl+C` | Quit to shell |
| `m` | Return to mode selection |
| `?` | Help overlay |
| `f` | Toggle temperature unit (C/F) |
| `j` / `k` | Scroll (processes, connections, drivers; disk in Tech Mode) |
| `c` / `M` / `n` / `p` | Sort by CPU / Memory / Name / PID (Section 7) |
| `r` | Manual refresh (Section 9 - Drivers) |

## Platform Support

| Platform | Target | Composite release requirement |
|----------|--------|------------------------|
| Windows x86_64 | `x86_64-pc-windows-msvc` | CLI/TUI + GUI + managed/native lifecycle |
| macOS x86_64 | `x86_64-apple-darwin` | CLI/TUI + GUI in universal PKG, native Intel qualification |
| macOS ARM64 | `aarch64-apple-darwin` | CLI/TUI + GUI in universal PKG, native Apple Silicon qualification |
| Linux GNU x86_64 | `x86_64-unknown-linux-gnu` | CLI/TUI + GUI + private runtime + managed lifecycle |
| Linux GNU ARM64 | `aarch64-unknown-linux-gnu` | CLI/TUI + GUI + private runtime + managed lifecycle |
| Linux musl x86_64 | `x86_64-unknown-linux-musl` | CLI/TUI + GUI + private runtime + managed lifecycle |

These are the six exact release targets. The x86_64 artifacts cover both Intel
and AMD processors. Windows ARM64 and Linux musl ARM64 are not implied by the
word “ARM” and are not part of this release matrix.

## Performance and Release Trust

Publishing waits for successful CI on the exact release commit as well as
native installer qualification. A later failed or pending run cannot be
replaced with an older success. See [ADR 0019](docs/adr/0019-exact-candidate-ci-publication-barrier.md).

The GUI keeps collector sampling live while publishing bounded, latest-only
projections so a slow renderer cannot create work backlog. In a visible window,
fast-topic samples must reach the GUI at least once per second after renderer
optimization; hidden/tray mode may coalesce work to the summary data it needs.
Release builds must pass Native SDK strict checks, lifecycle and compatibility
matrices, path-leak scans and short performance checks. Each CPU check
measures 45 seconds of terminal use, the visible app or the hidden app.
On Mac and Windows, each check allows 15 seconds for startup. The
[Mac report](docs/adr/0030-mac-terminal-cpu.md) also shows CPU from launch
and counts peak memory from launch. Linux measures from launch. Reports show
the [original goals and release limits](docs/next-version-targets.md).
On macOS, [page response checks](docs/adr/0029-mac-page-response.md) measure
how long it takes to see the selected page. Live updates keep their own drawing limit.
On [GitHub-hosted Macs](docs/adr/0032-hosted-mac-window-samples.md), we
check each page and mode and count delays across all 170 actions in each
window. At least 95% must finish within 102 ms. Only one can take more than
250 ms and none can take more than 500 ms. Local Mac tests keep their
stricter limits.
The Mac navigation results accepted for 4.2.0 appear in
[ADR 0027](docs/adr/0027-macos-420-release-decision.md).

Qualified release assets include SHA-256 sidecars, an SPDX SBOM, and GitHub
artifact attestations. After a public release, verify a downloaded asset with:

```sh
gh attestation verify <asset> -R QubeTX/qube-system-diagnostics
```

Attestation proves the repository, workflow, commit, and artifact digest that
produced the bytes. It is not a commercial code-signing identity and does not
eliminate Windows SmartScreen warnings.

### Platform-Specific Features

- **Windows**: authoritative Setup API/Config Manager driver health, memory-module inventory, multi-GPU inventory and NVIDIA telemetry, display topology/brightness, physical-disk health and explicit reliability availability, battery/power state, hardware identity, native network link state/speed, hardware-monitor WMI bridges, and guarded read-only Dell AWCC thermal enumeration
- **Linux**: sysfs-based driver scanning, PCI device enumeration, ALSA audio detection
- **macOS** reads processor groups, displays, sound devices, network ports and input devices through native system services. Thermals groups the available sensors, including the storage temperature on Macs with a readable NVMe health log, and reports thermal pressure. Fans show a percentage of their reported maximum speed when available. Open a reading to inspect its source and measured value.

`sd300 snapshot --json` provides a noninteractive, privacy-redacted diagnostic
record; `sd300 capabilities --json` distinguishes available, unavailable,
unsupported, permission-denied, contradictory, and error states instead of
inventing zero-valued telemetry. Add `--include-sensitive` only when explicitly
needed for a local JSON snapshot.

Temperature capabilities are reported independently for CPU, GPU, aggregate
temperature, and fans. Windows first consumes native/component data and supported
Libre/Open Hardware Monitor WMI bridges, then uses read-only Dell AWCC firmware
operations when present, with ACPI as a fallback. Some low-level or vendor sensors
require an elevated provider; SD-300 reports that permission boundary and continues
showing any independently available GPU temperature instead of treating all thermal
telemetry as unsupported.

## Screenshots

*Coming soon*

## License

PolyForm Noncommercial 1.0.0 - see [LICENSE.md](LICENSE.md).

Built by [QubeTX](https://github.com/QubeTX).


### Optional network companion

The terminal's **N** panel and the app's **Network** section can run the installed
public ND-300 4.0.1 companion. Standard and deep scans explicitly skip speed
tests. SpeedQX is a separate bandwidth-consuming action with a displayed budget
and a fresh, optional M-Lab consent choice. Monitoring continues during scans;
cancellation never invokes network repairs. Unknown companion versions are
reported separately. Results stay in memory until exported, and redacted exports
omit imported free-form details.

Optional setup is a separate confirmation in both interfaces. The TUI uses **i**
inside the **N** panel; the GUI provides **Install optional ND-300**. The CLI
`sd300 tools nd300` describes the exact operation; `--install --accept` consents.
Setup uses the official release archive with a platform-specific pinned checksum,
keeps existing installations, and verifies both executables. The independent
per-user ND-300 directory survives SD-300 removal and carries its own standalone
receipt. No PATH changes, elevated install, diagnostic, repair or bandwidth test
is implied by setup. Optional-tool ownership is independent of SD-300 removal.


Optional SMART helper setup is available with **h** in the terminal's companion
panel, the app's **Install optional SMART helper** action, or
`sd300 tools smartctl --install --accept`. Inspect `sd300 tools smartctl` first
for the platform's exact operation. Windows uses a checksum-pinned, unelevated
component extraction; macOS uses existing Homebrew; Debian/Ubuntu and Alpine
extract authenticated packages without running their service scripts. Missing
runtime dependencies or unsupported package managers leave ordinary monitoring
available with a specific setup instruction. Setup does not authorize a device
self-test, repair, disk setting change, or privileged read.

A privileged SMART read is a separate operation. In the TUI, select a physical
drive under Storage and press **A**; in the GUI, use **Review read…** in Storage.
Review the device, helper path and checksum, then explicitly allow that read.
Only a short-lived worker requests OS authorization. Monitoring stays
unprivileged and responsive. The read has a twelve-second limit, authentication
expires after one minute, and cancellation preserves the previous result.
Linux needs PolicyKit and a registered graphical authentication agent; a
headless session retains ordinary unprivileged monitoring. No repair, self-test,
service or disk-setting change is performed. Captured results remain in memory
and appear in explicit schema-2 exports with identifier redaction.
