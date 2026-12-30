# SD-300 reader and storage trials

## Decision

Keep the shared Rust engine on all six targets. These trials show an accuracy benefit from native data sources. They do not establish a whole-app performance win from changing languages. The two reader clients were close and the small folder-walk advantage varied between trials. No product build, installer or runtime depends on Blood.

| Platform | Recommendation |
| --- | --- |
| macOS ARM64 | Retain the per-interface query, the native cycle counter and the separate pressure reading. Keep Blood experimental. |
| macOS Intel | Keep Rust. [Blood's deployment settings](https://github.com/anomalyco/blood/blob/v0.0.26/docs/blood-defaults.md#L83-L86) require at least macOS 14.4, above the app's 11.0 floor. The Intel target lacks native trial evidence. |
| Linux GNU x64 / ARM64 and musl x64 | Keep Rust. Test GNU x64 first if a native Linux comparison becomes available. Native ARM64, musl and connected-share behavior need their own evidence. |
| Windows x64 | Keep Rust. Verify direct page file readings with paging enabled and disabled. Qualify connected shares, junctions, offline placeholders and interruptions on Windows before rollout. |

See the [Blood target matrix](https://github.com/anomalyco/blood/blob/v0.0.26/docs/targets.md) for the distinctions between building, emulation and native execution.

## What transferred from Switchblade

The installed Mac app was Switchblade 0.1.0 build 4. Its [monitor](https://github.com/anomalyco/switchblade/blob/v0.1.0/src/system/system_monitor.blood) schedules samples, while its [Mac host](https://github.com/anomalyco/switchblade/blob/v0.1.0/libs/switchblade_host/mac/sysmon_mac.m) calls the operating system. Its storage walk runs separately and updates the UI progressively. The reviewed release's working directory walker was Mac-specific. SD-300 uses a separate Rust implementation for both frontends.

- IOKit and System Information agreed on 14 cycles on this Mac. The old snapshot had no count. The new snapshot returned 14. Charge units remain unchanged. OS memory pressure was Normal. Linux displays measured memory stall percentages over ten seconds. Windows uses actual page counts with the host page size. Failed enumeration is unavailable in the UI and nullable in schema 2.
- Whole-reader means for four alternating 25-sample runs ranged from 0.183 to 0.209 ms using the old query and 0.289 to 0.297 ms using a candidate routing table reader. The candidate was dropped. An independent change prefers active Mac en-numbered interfaces or Linux device-backed links over tunnels. This is a heuristic. It preserves per-link readings and falls back to all non-loopback links when no preferred link is up. Multiple paths may still overlap.
- The existing activity and health lanes remain independent. Drive capacity, file length, allocated blocks and recoverable space are different measures. Browser and scan results never enter the diagnostic snapshot, reports or persisted settings. Access to a share uses the current OS connection.

## Matched experiments on Apple Silicon

Release builds of Blood 0.0.26 and optimized Rust 1.95 use the same small C host for OS access. Both clients drive recursion, accumulate file sizes and classify pressure or accumulate network deltas. A pressure run makes 20,000 queries. Each network run makes 1,000 captures, skipping loopback. The first rate needs two captures. Counter changes depend on live traffic. The benchmark simplifies interface identity, refresh cadence and errors, so a passing trial is insufficient for production equivalence.

The harness rotates execution order, excludes one warm-up per executable and retains 12 runs per workload per round. Each trial starts a process. Values are medians in milliseconds except for peak resident memory. First result includes startup and delivery to the observing parent. Figures for CPU, memory and first result come from round two.

| Workload | Client | Elapsed, round 1 | Elapsed, round 2 | CPU | Peak MiB | First result |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Pressure | Rust | 16.703 | 16.523 | 15.639 | 1.500 | 1.690 |
| Pressure | Blood | 16.684 | 16.460 | 15.540 | 1.453 | 1.679 |
| Per interface | Rust | 11.625 | 11.538 | 10.666 | 1.531 | 1.639 |
| Per interface | Blood | 11.668 | 11.633 | 10.767 | 1.484 | 1.685 |
| Routing table | Rust | 30.670 | 30.576 | 29.723 | 1.516 | 1.614 |
| Routing table | Blood | 30.717 | 30.684 | 29.835 | 1.469 | 1.634 |
| Local walk | Rust | 8.947 | 8.586 | 7.588 | 1.578 | 1.909 |
| Local walk | Blood | 8.566 | 8.506 | 7.657 | 1.531 | 1.801 |

Across both rounds the isolated clients and the SD-300 worker agreed with filesystem metadata on 6,000 files under 60 nested branches with sparse files and a symlink loop. Round two counted 16,116,984,510 logical and 24,571,904 allocated bytes. The production worker took 11.264 ms elapsed, 10.246 ms CPU and 7.562 MiB peak, with a useful result in 3.260 ms. The first version sent an empty progress frame and waited until completion to send counts on short walks. Sending the first count promptly cut observed time to useful output from 10.911 ms.

The full worker includes mount checks, bounded rows, skip accounting, duplicate tracking and JSON progress. Compare the two experimental clients to one another only. The isolated walker rejects multiply linked files. The product walker deduplicates them. A store-and-forward server, native Windows paths, slow storage and user-facing latency can all change the result.

## Reproduce the matched trials

Use a Mac with a startup Data volume and a local temporary directory. Run from the repository root with the reviewed Blood 0.0.26 executable on PATH. Commands use disposable build outputs.

~~~sh
mkdir -p target/compare
cargo build --release --locked --bin sd300
clang -O3 -c experiments/readers/host.c -o target/compare/host.o
rustc --edition 2021 -O -C link-arg=target/compare/host.o experiments/readers/main.rs -o target/compare/rust-reader
(cd experiments/readers && blood build --offline --release -o ../../target/compare/blood-reader)
python3 experiments/readers/compare.py target/compare/rust-reader target/compare/blood-reader target/release/sd300 > target/compare/trials.json
~~~

The benchmark creates only its own local fixture. Do not point the simplified benchmark at user files or shares. The live analyzer has its own safeguards. Opening Disk starts no analyzer. Local and Network enumerate offered mounts separately. Opening a folder lists its immediate subfolders. Scan starts a new count in a dedicated child process. Each request owns its pipes. Cancellation closes the old output pipe, discards buffered messages and stops the worker. The controller waits for the old child to exit before launching another. A blocked kernel call can delay reaping. The worker stops after 15 seconds without progress as observed by its parent.

Completed results retain up to 1,024 entries. Other file totals still count. Limits on depth (128) and tracked multiple-link identities (131,072) produce incomplete results. Up to 16 parent views are held for Back. Files without representable display names can contribute to totals without being listed. Nested mounts, symlinks and detected remote-only placeholders are skipped. Unknown Linux FUSE providers are excluded. Windows rejects reparse points, including some available files. File servers may misreport allocated sizes or IDs. A missing allocation or ambiguous zero on a nonempty remote file selects logical ranking across the entire result.

## Whole-app observations

Measured on an Apple Silicon M6 with macOS 27.3.1, local optimized builds and the analyzer closed. Baseline was e30131d. The feature build included the reader changes and analyzer before the final pressure-row presentation and faster first-result polling. CLI SHA-256 began with cb73b36081b0, GUI 78cb0553a0ce and engine 2ed72cd923c5. These are development measurements, separate from hosted qualification. The local foreground user session remained active. Treat single windows as descriptive, especially for the process inventory.

### Efficiency

One run per configuration, each with a 15-second launch window followed by 45 seconds, including owned workers. CPU is percent of one logical core. Memory shows the maximum summed RSS and physical footprint in MiB. Values are baseline → feature.

| Session | CPU during launch | Steady CPU | Peak RSS | Physical footprint |
| --- | ---: | ---: | ---: | ---: |
| Terminal 80×24 | 1.742 → 1.995 | 1.619 → 1.903 | 44.58 → 44.52 | 18.83 → 18.46 |
| Storage | 1.939 → 1.801 | 1.399 → 1.416 | 131.80 → 132.23 | 45.07 → 43.82 |
| Network | 1.912 → 2.012 | 1.337 → 1.600 | 133.36 → 132.70 | 45.53 → 43.77 |
| Hidden | 0.352 → 0.303 | 0.191 → 0.174 | 87.30 → 87.77 | 19.46 → 19.71 |

Foreground CPU rose in all three steady windows. Hidden CPU fell slightly. All processes shut down cleanly. All steady windows met the original 2% foreground and 1% hidden goals. Launch-inclusive terminal CPU reached 2.052% and launch-window Network CPU reached 2.012%. The [release limits](next-version-targets.md) are 3% and 2% respectively for foreground and hidden steady CPU, 152 MiB peak RSS and 302 MiB footprint. The original memory goals are 150 and 300 MiB. Energy was not measured.

### Collection speed

The optimized sequential profiler sampled Overview 15 times per build. Mean and p95 milliseconds follow. Process counts and load vary on a live machine. CPU and process collection code did not change in this comparison.

| Reader | Mean before → feature | p95 before → feature |
| --- | ---: | ---: |
| CPU | 0.061 → 0.088 | 0.087 → 0.131 |
| Memory | 0.020 → 0.025 | 0.027 → 0.038 |
| Network | 0.227 → 0.212 | 0.274 → 0.261 |
| Processes | 5.456 → 6.284 | 6.334 → 7.140 |

The memory sample now includes pressure. The first terminal pressure row appeared about one second after switching from the initial chooser. The sequential profiler excludes display transport. Per-reader on-screen age, missed samples and equivalent live Blood results inside the complete app remain unqualified.

### Responsiveness

The real PTY harness measured chooser startup at 8.24 → 5.64 ms, input p95 at 1.53 → 1.76 ms and section input p95 at 3.43 → 4.03 ms. These are below the original 50 ms input goal and 52 ms release limit. A separate analyzer exercise exposed a wait for the 50 ms monitor poll. The final version checks early results independently. Five folder opens fell from 53–59 ms on the repeat before the change to 7–21 ms on the final exercise.

The final PTY fixture issued Cancel in 3.88 ms and restored Back in 3.89 ms. With 30,002 files it received a first count after 22.90 ms, then deliberately suspended only its own worker. Filtering took 3.51 ms during the stall. The list retained a partial count after 15.02 seconds. A fresh retry counted all files in 111.88 ms. This measures completion of a new scan, separate from input feedback. The test checked that the worker was gone and the terminal exited. The AppKit exercise opened the analyzer without scanning, selected a local folder using the actual controls, confirmed two files, explored a subfolder and restored results.

### Verification boundaries

The Rust library, CLI and GUI engine were checked for macOS x64 and ARM64, Windows x64, Linux GNU x64 and ARM64, and Linux musl x64. Native execution was limited to Apple Silicon. No live NAS was used. A deliberately stalled process does not replicate a server disconnect or kernel-level I/O wait. Windows mapped drives and UNC connections, real Linux mounts, Intel behavior, permission changes, removable drive loss, cloud providers and reconnection to a changed server need native qualification. Real GUI frame p95 and maximum live refresh remain unmeasured for this candidate. The original goals are 16.7 and 100 ms respectively, with release limits of 18.7 and 102 ms. No waiver or release is implied.

Run the analyzer-specific checks separately from CPU measurements. The PTY test uses the same pyte and psutil dependencies as the existing terminal qualification script. The automation build must have the matching CLI alongside the GUI and engine, with an isolated home. Only the qualification build accepts the extra AppKit test flag.

~~~sh
cargo test --locked
cargo test --locked --manifest-path gui-engine/Cargo.toml
python3 scripts/qualify-space.py target/release/sd300 --stall
SD300_GUI_QUALIFICATION_AUTOMATION=1 bash scripts/build-native-gui.sh macos-arm64
~~~

For the Native SDK model test on this Mac, the installed Zig could not parse the newest SDK headers. The compatible Command Line Tools SDK worked with the project's existing include and framework options.

~~~sh
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
npm --prefix gui test -- "-Dsystem-include-dir=$sdk/usr/include" "-Dsystem-framework-dir=$sdk/System/Library/Frameworks"
npm --prefix gui run check
~~~
