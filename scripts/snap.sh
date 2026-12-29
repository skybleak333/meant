#!/bin/zsh
# Pictures of the app's own windows, taken by the app itself: snap.sh <light|dark> <out-dir> <scene>...
# Needs no screen recording permission. The desktop behind the panel stays white; shoot.sh shows the panel over real windows.
cd "${0:A:h}/.." || exit 1
look=$1; out=$2; shift 2
mkdir -p "$out"
for scene in "$@"; do
  dist/Meant.app/Contents/MacOS/Meant --demo "$scene" --appearance "$look" --snapshot "$out/$scene" ${=EXTRA} >/dev/null 2>&1
done
ls "$out"
