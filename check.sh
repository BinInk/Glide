#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
target="$(uname -m)-apple-macosx14.0"
for plist in Bundle/*.plist Bundle/*.entitlements; do
    plutil -lint "$plist"
done
for script in ./*.sh Signing/*.sh; do
    /bin/bash -n "$script"
done
xcrun swiftc -swift-version 5 -target "$target" -typecheck Sources/*.swift
xcrun swiftc -swift-version 5 -target "$target" -typecheck CLI/main.swift Sources/LocalAction.swift Sources/JSONLayout.swift
xcrun swiftc -swift-version 5 -target "$target" -application-extension -parse-as-library -typecheck Finder/FinderMenu.swift Sources/Templates.swift Sources/FinderActionMap.swift
