#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build_root="${GLIDE_BUILD_DIR:-build}"
# An existing, verified local build can be repackaged without re-signing it.
if [[ $# -eq 1 && "$1" == --public-preview ]]; then
    source Signing/preview.sh
    build_root=build/public-preview
    ./build.sh --public-preview
    app="$build_root/Glide.app"
elif [[ $# -gt 0 ]]; then
    echo "用法：./package.sh [--public-preview]" >&2
    exit 2
elif [[ -n "${GLIDE_PACKAGE_APP:-}" ]]; then
    app="$GLIDE_PACKAGE_APP"
else
    ./build.sh
    app="$build_root/Glide.app"
fi
mkdir -p "$build_root"
stage=$(mktemp -d "$build_root/.package.XXXXXXXX")
mounted=""
cleanup() {
    if [[ -n "$mounted" ]]; then
        hdiutil detach "$mounted" >/dev/null || { echo "请先推出 $mounted，暂存文件位于 $stage" >&2; return; }
    fi
    rm -r -- "$stage"
}
trap cleanup EXIT
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Bundle/App.plist)
for prop in CFBundleShortVersionString CFBundleVersion CFBundleIdentifier; do
    [[ "$(/usr/libexec/PlistBuddy -c "Print :$prop" Bundle/App.plist)" == "$(/usr/libexec/PlistBuddy -c "Print :$prop" "$app/Contents/Info.plist")" ]] || { echo "版本或标识不匹配 $prop" >&2; exit 1; }
done
filename="Glide-$version.dmg"
if [[ $# -eq 1 ]]; then filename="Glide-$version-$(uname -m).dmg"; fi
payload="$stage/contents"
mkdir "$payload"
ditto "$app" "$payload/Glide.app"
if [[ $# -eq 1 ]]; then
    glide_verify_preview "$payload/Glide.app"
else
    ./verify-signing.sh "$payload/Glide.app"
fi
ln -s /Applications "$payload/Applications"
xcrun swiftc -import-objc-header Packaging/Alias.h Packaging/Installer.swift -o "$stage/layout"
# Work only on our own mounted image. Never ask Finder to rearrange an open window.
hdiutil create -quiet -srcfolder "$payload" -volname Glide -fs HFS+ -format UDRW -size 96m "$stage/edit.dmg"
hdiutil attach -noautoopen -nobrowse -noverify -plist "$stage/edit.dmg" > "$stage/mount.plist"
mounted=$(/usr/libexec/PlistBuddy -c 'Print :system-entities' "$stage/mount.plist" | sed -n 's/^ *mount-point = //p' | head -1)
[[ "$mounted" == /Volumes/* && -d "$mounted/Glide.app" ]] || { echo "无法定位磁盘映像" >&2; exit 1; }
"$stage/layout" "$mounted" website/media/lake.jpg "$version" "$stage/art.png"
test -s "$mounted/.DS_Store" && test -s "$mounted/.background/Glide.tiff"
test "$(readlink "$mounted/Applications")" = /Applications
hdiutil detach "$mounted" >/dev/null
mounted=""
hdiutil convert -quiet "$stage/edit.dmg" -format UDZO -imagekey zlib-level=9 -o "$stage/$filename"
hdiutil verify -quiet "$stage/$filename"
(cd "$stage"; shasum -a 256 "$filename" > "$filename.sha256")
mv -f "$stage/$filename" "$build_root/$filename"
mv -f "$stage/$filename.sha256" "$build_root/$filename.sha256"
mv -f "$stage/art.png" "$build_root/Glide-$version.png"
printf 'PASS  %s\n' "$build_root/$filename"
