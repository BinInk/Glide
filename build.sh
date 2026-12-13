#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source Signing/local.sh
glide_check_local_identity
glide_check_installed
build_root="${GLIDE_BUILD_DIR:-build}"
mkdir -p "$build_root"
stage=$(mktemp -d "$build_root/.stage.XXXXXXXX")
trap 'rm -r -- "$stage"' EXIT
app_name="Glide.app"
staged_app="$stage/$app_name"
out="$staged_app/Contents"
ext="$out/PlugIns/FinderMenu.appex"
mkdir -p "$out/Helpers" "$out/MacOS" "$out/Resources" "$ext/Contents/MacOS"

target="$(uname -m)-apple-macosx14.0"
xcrun swiftc -swift-version 5 -O -target "$target" CLI/main.swift Sources/LocalAction.swift Sources/JSONLayout.swift -o "$out/Helpers/mackit"
xcrun swiftc -swift-version 5 -O -target "$target" Sources/*.swift -o "$out/MacOS/MacKit"
xcrun swiftc -swift-version 5 -O -target "$target" -application-extension -parse-as-library \
    Finder/FinderMenu.swift Sources/Templates.swift Sources/FinderActionMap.swift -Xlinker -e -Xlinker _NSExtensionMain -o "$ext/Contents/MacOS/FinderMenu"
cp Bundle/App.plist "$out/Info.plist"
cp Bundle/Glide.icns "$out/Resources/"
cp -R Bundle/MarkdownRenderers "$out/Resources/"
cp -R Bundle/ProviderMarks "$out/Resources/"
cp Bundle/Finder.plist "$ext/Contents/Info.plist"
plutil -lint "$out/Info.plist" "$ext/Contents/Info.plist"
glide_sign_bundle "$staged_app"

# Both directories are on the same volume. Publish the signed bundle in one filesystem operation.
xcrun swift - "$staged_app" "$build_root/$app_name" <<'SWIFT'
import Darwin
let staged = CommandLine.arguments[1]
let destination = CommandLine.arguments[2]
if renamex_np(staged, destination, UInt32(RENAME_EXCL)) != 0 {
    guard errno == EEXIST, renamex_np(staged, destination, UInt32(RENAME_SWAP)) == 0 else {
        perror("发布应用失败")
        exit(EXIT_FAILURE)
    }
}
SWIFT
