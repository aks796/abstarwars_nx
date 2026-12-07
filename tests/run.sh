#!/bin/sh
# Host checks of the controller logic (no Switch needed):
#   ctl_test.lua -- absw_ctl.lua against a mock of the game's Lua (LuaJIT)
#   sct/sct.c    -- absw_input.c's screen changes and first focus, its menus
#                   section compiled on the host with a few stand-ins
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/../source"
OUT="${TMPDIR:-/tmp}/absw_tests.$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
luajit "$HERE/ctl_test.lua" "$SRC/absw_ctl.lua" > "$OUT/lua.txt" 2>&1 || { cat "$OUT/lua.txt"; exit 1; }
tail -1 "$OUT/lua.txt"
python3 - "$SRC/absw_input.c" "$OUT" <<'PY'
import sys
src = open(sys.argv[1]).read()
a = src.index('#define MEMS 8'); b = src.index('static Mutex g_draw_lock;')
c = src.index('/* ------------------------------------------------------------- menus */')
d = src.index('/* ------------------------------------------------------ a held button */')
open(sys.argv[2] + '/state.inc', 'w').write(src[a:b])
open(sys.argv[2] + '/menus.inc', 'w').write(src[c:d])
PY
cc -O0 -I "$OUT" -I "$HERE/sct" -I "$SRC" -o "$OUT/sct" "$HERE/sct/sct.c" -lm
"$OUT/sct" > "$OUT/sct.txt" || { cat "$OUT/sct.txt"; exit 1; }
grep -- '->' "$OUT/sct.txt"
# the focus ring's outlines over the KA3D sheets, when the APK's unzip is
# beside the port (../source/assets)
if [ -d "$HERE/../../source/assets" ]; then
  sh "$HERE/shape/run.sh" "$HERE/../../source/assets" BUTTON_PLAY ICON_BACK BUTTON_LEVEL_TATOOINE_1 FALCON_SMALL_PACK \
    > "$OUT/shape.txt" 2>&1 || { cat "$OUT/shape.txt"; exit 1; }
  head -1 "$OUT/shape.txt"
  grep -c ': sprite.*-> outline' "$OUT/shape.txt" | sed 's/^/shape: outlines worked out: /'
fi
