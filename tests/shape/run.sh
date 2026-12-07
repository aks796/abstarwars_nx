#!/bin/sh
# absw_shape.c on the host, over an unzipped APK's assets/:
#   tests/shape/run.sh <apk unzip>/assets [SPRITE ...]
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/../../source"
OUT="${TMPDIR:-/tmp}/absw_shape.$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
cc -O1 -w -I "$HERE" -I "$HERE/../sct" -I "$SRC" -o "$OUT/shape" "$HERE/shape_test.c" -lz -lm
A="$1"; shift
TMPDIR="$OUT" "$OUT/shape" "$A" "$@"
