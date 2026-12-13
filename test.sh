#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test_dir=$(mktemp -d)
trap 'rm -r -- "$test_dir"' EXIT
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != Sources/main.swift ]]; then
        sources+=("$source")
    fi
done
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" "${sources[@]}" Tests/*.swift -o "$test_dir/check"
cp -R Bundle/ProviderMarks "$test_dir/"
"$test_dir/check" "$test_dir" "$@"
