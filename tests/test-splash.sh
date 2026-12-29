#!/bin/sh
# src/splash.c, drawing into a file.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

"${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$W/splash" "$here/src/splash.c"
S="$W/splash"
export BASSOS_SPLASH_FB="$W/fb" BASSOS_SPLASH_ASSET="$here/assets/splash.bin" BASSOS_SPLASH_PENDING="$W/pending"

px() { python3 -c "import sys; d=open(sys.argv[1],'rb').read(); o=(int(sys.argv[3])*720+int(sys.argv[2]))*4; print('%02x%02x%02x' % (d[o+2], d[o+1], d[o]))" "$W/fb" "$1" "$2"; }
python3 - "$BASSOS_SPLASH_ASSET" "$W/logo" <<'EOF'
import struct, sys
d = open(sys.argv[1], "rb").read()
assert d[:4] == b"BSPL" and d[4] == 2
w, h, _, _, lg, ft = struct.unpack_from("<HHHHII", d, 6)
assert (w, h) == (720, 720)
out = bytearray()
for i in range(22, 22 + lg, 4):
    n, r, g, b = d[i:i + 4]
    out += bytes((b, g, r, 0)) * (n + 1)
assert len(out) == w * h * 4, len(out)
open(sys.argv[2], "wb").write(out)
EOF

: > "$W/fb"; : > "$W/pending"
"$S" --logo || fail "--logo"
cmp -s "$W/fb" "$W/logo" || fail "--logo did not draw the asset's logo"
[ ! -e "$W/pending" ] || fail "--logo left the pending mark"
echo "logo OK"

: > "$W/pending"
"$S" --important 45 "EXPANDING STORAGE" &
pill=$!
sleep 1
cmp -s "$W/fb" "$W/logo" || fail "the pill did not wait for the logo"
rm -f "$W/pending"
wait "$pill" || fail "the pill failed"
cmp -s "$W/fb" "$W/logo" && fail "no pill was drawn"
[ "$(px 360 120)" = "$(cp "$W/fb" "$W/keep"; cp "$W/logo" "$W/fb"; px 360 120; cp "$W/keep" "$W/fb")" ] \
	|| fail "the pill drew outside its band"
echo "pill waits for the logo, then draws OK"

cp "$W/logo" "$W/fb"
"$S" --important -1 "SOMETHING IS WRONG WITH THE CARD, A LONG LINE"
"$S" --important 10 "OK"
cp "$W/fb" "$W/after-long"
cp "$W/logo" "$W/fb"
"$S" --important 10 "OK"
cmp -s "$W/fb" "$W/after-long" || fail "a long pill showed around a shorter one"
echo "a shorter pill covers a longer one OK"

cp "$W/logo" "$W/fb"
for bad in "--battery" "--battery x" "--battery ''" "--battery 101" "--battery -2" "--important 45" "--important 45 ''" "--important x MSG" "--important -2 MSG" "" "--pill 45 MSG"; do
	if eval "\"$S\" $bad" 2>/dev/null; then fail "bassos-splash $bad should fail"; fi
done
cmp -s "$W/fb" "$W/logo" || fail "a wrong call drew"
echo "wrong calls draw nothing OK"

S_FILL=787878
"$S" --battery 50 || fail "--battery"
[ "$(px 360 5)" = 000000 ] || fail "the battery left the logo"
[ "$(px 240 200)" = "$S_FILL" ] && [ "$(px 460 200)" = 000000 ] || fail "half full: $(px 240 200) $(px 460 200)"
[ "$(px 353 242)" = f2f2f2 ] || fail "no bolt: $(px 353 242)"
"$S" --battery 100
[ "$(px 460 200)" = "$S_FILL" ] && [ "$(px 353 242)" = "$S_FILL" ] || fail "full: $(px 460 200) $(px 353 242)"
"$S" --battery -1
[ "$(px 240 200)" = 000000 ] || fail "an unknown battery has a fill"
echo "battery OK"
