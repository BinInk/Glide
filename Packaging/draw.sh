#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
swiftc -O Packaging/Lake.swift -o "$stage/lake"
"$stage/lake" "$stage/lake.jpg"
{
    printf "window.glideDemoLake='data:image/jpeg;base64,"
    base64 -i "$stage/lake.jpg" | tr -d '\n'
    printf "';\n"
} > "$stage/offline-lake.js"
cp "$stage/lake.jpg" "$stage/offline-lake.js" website/media/
