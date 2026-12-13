#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build_root="${GLIDE_BUILD_DIR:-build}"
./build.sh
stage=$(mktemp -d "$build_root/.package.XXXXXXXX")
trap 'rm -r -- "$stage"' EXIT
payload="$stage/内容"
mkdir "$payload"
ditto "$build_root/Glide.app" "$payload/Glide.app"
./verify-signing.sh "$payload/Glide.app"
ln -s /Applications "$payload/Applications"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Bundle/App.plist)
filename="Glide-$version.dmg"
hdiutil create -srcfolder "$payload" -volname "Glide" -fs HFS+ -format UDZO "$stage/$filename"
hdiutil verify "$stage/$filename"
mv -f "$stage/$filename" "$build_root/$filename"
