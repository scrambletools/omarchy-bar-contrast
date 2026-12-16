#!/bin/bash

# Usage: strip.sh <background-link> <screen-width> <screen-height> <scale> <x> <y> <width> <height> <out.png>

set -euo pipefail

link=$1 screen_width=$2 screen_height=$3 scale=$4
rect_x=$5 rect_y=$6 rect_width=$7 rect_height=$8 out=$9

path=$(readlink -f "$link")
[[ -f $path ]] || exit 1
case ${path,,} in
*.mp4 | *.m4v | *.mov | *.webm | *.mkv | *.avi) exit 1 ;;
esac

magick_bounded() {
  MAGICK_MEMORY_LIMIT=512MiB MAGICK_MAP_LIMIT=0 MAGICK_DISK_LIMIT=0 MAGICK_THREAD_LIMIT=2 \
    timeout --kill-after=1s 10s magick "$@" 2>/dev/null
}

dimensions=$(magick_bounded identify -ping -format '%w %h\n' "$path[0]") || exit 1
read -r native_width native_height <<<"$dimensions"
[[ $native_width =~ ^[0-9]+$ && $native_height =~ ^[0-9]+$ ]] || exit 1

# Same cover scaling and centering as Qt's PreserveAspectCrop at the screen's device size.
read -r crop resize < <(awk \
  -v nw="$native_width" -v nh="$native_height" -v sw="$screen_width" -v sh="$screen_height" -v s="$scale" \
  -v rx="$rect_x" -v ry="$rect_y" -v rw="$rect_width" -v rh="$rect_height" '
  function round(v) { return int(v + 0.5) }
  function ceil(v) { return v == int(v) ? v : int(v) + 1 }
  BEGIN {
    dw = round(sw * s); dh = round(sh * s)
    if (nw <= 0 || nh <= 0 || dw <= 0 || dh <= 0 || rw <= 0 || rh <= 0) exit 1
    cover = dw / nw
    if (dh / nh > cover) cover = dh / nh
    ox = (round(nw * cover) - dw) / 2
    oy = (round(nh * cover) - dh) / 2
    x0 = int((rx * s + ox) / cover); y0 = int((ry * s + oy) / cover)
    x1 = ceil(((rx + rw) * s + ox) / cover); y1 = ceil(((ry + rh) * s + oy) / cover)
    if (x0 < 0) x0 = 0
    if (y0 < 0) y0 = 0
    if (x1 > nw) x1 = nw
    if (y1 > nh) y1 = nh
    if (x1 <= x0 || y1 <= y0) exit 1
    printf "%dx%d+%d+%d %dx%d\n", x1 - x0, y1 - y0, x0, y0, round(rw * s), round(rh * s)
  }')
[[ -n $crop && -n $resize ]] || exit 1

mkdir -p "$(dirname "$out")"
partial="$out.partial"
trap 'rm -f "$partial"' EXIT
magick_bounded "$path[0]" -crop "$crop" +repage -resize "$resize!" \
  -alpha off -colorspace sRGB -depth 8 "PNG24:$partial"
mv -f "$partial" "$out"

prefix=${out%-*}
for old in "$prefix"-*.png; do
  [[ $old == "$out" ]] || rm -f "$old"
done

printf '%s\n' "$out"
