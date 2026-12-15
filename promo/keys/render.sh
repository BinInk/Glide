#!/bin/bash
# Render keycaps as a single sprite and one shared shadow. Requires clang++, Node and sharp.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
target="$here/../../website/media"
studio="$(mktemp -d -t glide-keys)"
trap 'rm -rf "$studio"' EXIT
cd "$studio"
node "$here/make.mjs"
clang++ -std=c++17 -O3 -ffast-math "$here/keys.cpp" -o keys
for layer in 0 1 2 3 4 5; do ./keys 1800 48 2 "$layer" > "$layer.rgba"; done
./keys 1200 48 1 -2 > shadow.rgba
cd "$here"
node - "$studio" <<'JS'
const sharp=require('sharp'), fs=require('node:fs'), dir=process.argv[2];
const read = key=>fs.readFileSync(dir+'/'+key+'.rgba');
const caps=Array.from({length:6},(_,i)=>({input:read(i),raw:{width:600,height:540,channels:4},
  top:Math.floor(i/3)*540,left:i%3*600}));
Promise.all([
  sharp({create:{width:1800,height:1080,channels:4,background:'#0000'}}).composite(caps)
    .webp({quality:94,alphaQuality:96,effort:5}).toFile(dir+'/caps.webp'),
  sharp(read('shadow'),{raw:{width:1200,height:960,channels:4}}).blur(1)
    .webp({quality:78,alphaQuality:78}).toFile(dir+'/shadow.webp')
]).catch(error=>{console.error(error);process.exitCode=1});
JS
cp "$studio/caps.webp" "$studio/shadow.webp" "$target/"
