#!/usr/bin/env bash
# Called by the target-pinned native GUI wrapper on its exact Mac host.
set -euo pipefail
target=$1
rust_target=$2
repo=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$repo"
[[ $(uname -s) == Darwin && $(rustc -vV | awk '/^host:/ {print $2}') == "$rust_target" ]]
[[ $(rustc --version | awk '{print $2}') == 1.95.0 ]]
case "$target/$rust_target" in
  macos-arm64/aarch64-apple-darwin) arch=arm64 ;;
  macos-x86_64/x86_64-apple-darwin) arch=x86_64 ;;
  *) exit 64 ;;
esac
export MACOSX_DEPLOYMENT_TARGET=11.0
stage="$repo/target/native-gui-stage/$target"
automation=${SD300_GUI_QUALIFICATION_AUTOMATION:-0}
if [[ $automation == 1 ]]; then stage+="-automation"; fi
bin="$stage/app/zig-out/bin"
mkdir -p "$bin/licenses"
if [[ ${SD300_SKIP_NPM_CI:-0} != 1 ]]; then npm --prefix gui ci --ignore-scripts; fi
version=$(node -p 'require("./gui/package.json").version')
node scripts/check-product-version-consistency.mjs --expected-target "$version" >/dev/null
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$repo=/src/sd300 --remap-path-prefix=$HOME=/build-user"
# Set the final install name at link time. Chained fixups are supported at the
# product's macOS 11 deployment floor. Check the actual linked dylib on this host.
cargo rustc --manifest-path gui-engine/Cargo.toml --release --locked --target "$rust_target" -- \
  -C strip=debuginfo -C link-arg=-Wl,-fixup_chains -C link-arg=-Wl,-install_name,@rpath/libsd300_engine.dylib
cp "gui-engine/target/$rust_target/release/libsd300_engine.dylib" "$bin"
xcrun tapi stubify -o "$stage/libsd300_engine.tbd" "$bin/libsd300_engine.dylib"
printf 'let buildVersion = "%s"\n' "$version" > "$stage/BuildVersion.swift"
xcrun clang -arch "$arch" -mmacosx-version-min=11.0 -O2 -c gui/src/platform/lifecycle_unix.c -o "$stage/lifecycle.o"
flags=()
if [[ $automation == 1 ]]; then
  flags+=(-D QUALIFICATION)
  xcrun clang -arch "$arch" -Wall -Wextra -Werror scripts/test-macos-nvme.c \
    -framework CoreFoundation -framework IOKit -o "$stage/test-macos-nvme"
  "$stage/test-macos-nvme"
fi
xcrun swiftc -swift-version 5 -target "$arch-apple-macosx11.0" -O -whole-module-optimization \
  -file-prefix-map "$repo=/src/sd300" -debug-prefix-map "$repo=/src/sd300" \
  -import-objc-header gui-macos/Engine.h "${flags[@]+"${flags[@]}"}" gui-macos/*.swift \
  "$stage/BuildVersion.swift" "$stage/lifecycle.o" "$stage/libsd300_engine.tbd" \
  -Xlinker -rpath -Xlinker @executable_path -o "$bin/sd300-gui"
install -m 644 LICENSE.md "$bin/licenses/PRODUCT-LICENSE.md"
install -m 644 gui/assets/fonts/IBM-PLEX-LICENSE.txt "$bin/licenses/IBM-PLEX-OFL-1.1.txt"
install -m 644 gui/node_modules/@native-sdk/cli/LICENSE "$bin/licenses/NATIVE-SDK-APACHE-2.0.txt"
node scripts/check-native-distribution.mjs gui "$stage/app/zig-out"
"$bin/sd300-gui" --self-test --json
node -e 'console.log(JSON.stringify({schema:1,target:process.argv[1],rust_target:process.argv[2],swift_version:process.argv[3],qualification_automation:process.argv[4]==="1",package_root:process.argv[5]}))' \
  "$target" "$rust_target" "$(xcrun swiftc --version | head -1)" "$automation" "$stage/app/zig-out"
