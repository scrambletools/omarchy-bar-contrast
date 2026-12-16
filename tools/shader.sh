#!/bin/bash

# Usage: tools/shader.sh build | check

set -euo pipefail

qsb_version=6.12.1
qsb=${QSB:-/usr/lib/qt6/bin/qsb}
root=$(cd "$(dirname "$0")/.." && pwd)

compile() {
  local found
  found=$("$qsb" --version 2>/dev/null) || {
    echo "qsb not found at $qsb" >&2
    exit 1
  }
  if [[ $found != "qsb $qsb_version" ]]; then
    echo "need qsb $qsb_version, found $found" >&2
    exit 1
  fi
  (cd "$root" && "$qsb" --glsl "100 es,120,150" --hlsl 50 --msl 12 -o "$1" contrast.frag)
}

digest() {
  sha256sum "$1" | cut -d ' ' -f 1
}

case ${1:-} in
build)
  compile contrast.frag.qsb
  echo "contrast.frag.qsb $(digest "$root/contrast.frag.qsb")"
  ;;
check)
  mkdir -p "$root/build"
  compile build/contrast.frag.qsb
  committed=$(digest "$root/contrast.frag.qsb")
  rebuilt=$(digest "$root/build/contrast.frag.qsb")
  echo "contrast.frag $(digest "$root/contrast.frag")"
  echo "contrast.frag.qsb $committed"
  echo "build/contrast.frag.qsb $rebuilt"
  if [[ $committed != "$rebuilt" ]]; then
    echo "contrast.frag.qsb does not match a fresh build of contrast.frag" >&2
    exit 1
  fi
  echo "contrast.frag.qsb matches a fresh build of contrast.frag"
  ;;
*)
  echo "Usage: tools/shader.sh build | check" >&2
  exit 2
  ;;
esac
