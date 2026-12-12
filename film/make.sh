#!/bin/bash
# Usage: film/make.sh [all|menu|touch|art]. No provider logins or live usage involved.
set -euo pipefail
cd "$(dirname "$0")"
job=${1:-all}
case "$job" in all|menu|touch|art) ;; *) echo "Expected all, menu, touch or art" >&2; exit 2;; esac
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then ../scripts/previews.sh; ./compile.sh; fi
ff() { ffmpeg -nostdin -hide_banner -loglevel error -y "$@"; }
movie() {
  local cut="$1" master="$2"
  ./build/score "build/$cut.wav" "--$cut"
  # Master once. Make a separately compressed, seekable copy for the site and repository.
  ./build/film --film "--$cut" 2>"build/$cut.log" | ff -f rawvideo -pix_fmt rgba -s 1920x1080 -r 30 -i - \
    -i "build/$cut.wav" -map 0:v -map 1:a -c:v libx264 -crf 17 -preset medium -pix_fmt yuv420p -profile:v high \
    -af "loudnorm=I=-13.8:LRA=11:TP=-1.9,aresample=48000" -c:a aac -b:a 256k -movflags +faststart "build/$cut-hq.mp4"
  mv "build/$cut-hq.mp4" "../media/$master.mp4"
  ff -i "../media/$master.mp4" -c:v libx264 -crf 22 -preset medium -g 60 -pix_fmt yuv420p \
    -c:a copy -movflags +faststart "../site/media/$cut-v2.mp4"
  ff -ss 9.4 -i "../media/$master.mp4" -frames:v 1 -q:v 2 "../site/media/$cut-poster.jpg"
}
art() {
  for subject in menu touch both; do
    ./build/film --poster "$subject" "../media/usage-bloom-$subject.png"
  done
  ./build/film --meadow build/garden.png
  ./build/film --pocket build/pocket.png
  cwebp -quiet -q 92 build/pocket.png -o ../site/media/pocket.webp
  ./build/film --textile build/textile.png
  cwebp -quiet -q 91 build/garden.png -o ../site/media/meadow.webp
  cwebp -quiet -q 88 -resize 1920 1080 build/textile.png -o ../site/media/waves.webp
  ./build/film --still 5.8 build/share.png
  ff -i build/share.png -vf scale=1200:675,crop=1200:630 -q:v 2 -frames:v 1 ../site/media/share.jpg
  (cd .. && build/previews --garden-loop) | ff -f rawvideo -pix_fmt rgba -s 1326x60 -r 30 -i - \
    -c:v libx264 -crf 15 -pix_fmt yuv420p -movflags +faststart ../site/media/garden-v2.mp4
  ./build/film --barloop | ff -f rawvideo -pix_fmt rgba -s 2008x60 -r 30 -i - \
    -c:v libx264 -crf 16 -preset medium -pix_fmt yuv420p -movflags +faststart ../site/media/strip-v2.mp4
  ff -i ../site/media/strip-v2.mp4 -frames:v 1 ../site/media/strip-v2.png
}
if [[ "$job" == all || "$job" == menu ]]; then movie menu usage-bloom-menu-bar; fi
if [[ "$job" == all || "$job" == touch ]]; then movie touch usage-bloom-launch-film; fi
if [[ "$job" == all || "$job" == art ]]; then art; fi
