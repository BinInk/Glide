#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != Sources/main.swift ]]; then sources+=("$source"); fi
done
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" "${sources[@]}" Previews/*.swift -o "$scratch/render"
mkdir -p "$scratch/isolated-user"
cp -R Bundle/ProviderMarks "$scratch/"
env CFFIXED_USER_HOME="$scratch/isolated-user" "$scratch/render" "$scratch" "${1:-$PWD/预览}"
