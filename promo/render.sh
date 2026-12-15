#!/bin/bash
# Render the original film, score and both 48-second editions. Run from any folder on macOS.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
media="$here/../website/media"
ffmpeg_bin="${FFMPEG:-ffmpeg}"
command -v "$ffmpeg_bin" >/dev/null || { echo "Install FFmpeg with libx264 and AAC, or set FFMPEG." >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp "$media/lake.jpg" "$work/"
swiftc -O "$here/Film.swift" -o "$work/render"

FFMPEG="$ffmpeg_bin" "${PYTHON:-python3}" "$here/Score.py" "$work/music.wav"
encode() {
  GLIDE_PORTRAIT="$1" "$work/render" "$work" | "$ffmpeg_bin" -v error -nostdin -y \
    -f rawvideo -pix_fmt bgra -video_size "$2" -framerate 60 -i pipe:0 -i "$work/music.wav" \
    -map 0:v -map 1:a -vf 'scale=out_color_matrix=bt709,format=yuv420p' \
    -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
    -c:v libx264 -profile:v high -level:v 4.2 -threads 4 -crf 17 -preset fast -g 120 \
    -force_key_frames '0,1.78,6.75,13.5,19.5,26.25,33,39,44.25' -c:a aac -b:a 192k \
    -movflags +faststart -metadata title='Glide · 周六，东岸见。' -metadata artist='BinInk' "$work/$3.mp4"
}
echo "Rendering landscape"
encode 0 1920x1080 glide
echo "Rendering portrait"
encode 1 1080x1920 glide-vertical
"$work/render" "$work" "$work"
"$ffmpeg_bin" -hide_banner -loglevel error -i "$work/still-0.png" -vf scale=1280:720 -frames:v 1 -update 1 "$work/cover.png"
cp "$work"/{glide.mp4,glide-vertical.mp4,cover.png} "$media/"
