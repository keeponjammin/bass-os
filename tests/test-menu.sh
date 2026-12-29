#!/bin/sh
# src/menu.c, drawing into a file, with a pipe for the buttons.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

"${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$W/menu" "$here/src/menu.c"
export BASSOS_SPLASH_ASSET="$here/assets/splash.bin" BASSOS_SPLASH_PENDING="$W/pending"

UP=544 DOWN=545 A=305 B=304 SELECT=314 START=315 POWER=116
key() {
	python3 - "$@" <<'PY'
import struct, sys
out = b""
for k in sys.argv[1:]:
    for v in ([1] if k[0] == "+" else [0] if k[0] == "-" else [1, 0]):
        out += struct.pack("llHHi", 0, 0, 1, int(k.lstrip("+-")), v)
sys.stdout.buffer.write(out)
PY
}
fresh() {
	M="$W/$1"
	mkdir -p "$M/in"
	mkfifo "$M/in/event3"
	export BASSOS_INPUT="$M/in" BASSOS_SPLASH_FB="$M/fb"
	exec 3<> "$M/in/event3"
}
pick() {
	name=$1 want=$2 key=$3 current=$4
	shift 4
	fresh "$name"
	key "$@" >&3
	rc=0
	got="$(timeout 10 "$W/menu" choose "" "$current" . First One "Another one" Two "Second one")" || rc=$?
	[ "$rc" = "$want" ] && [ "$got" = "$key" ] || fail "$name: exit $rc, picked '$got'"
}

fresh none
rc=0; "$W/menu" held || rc=$?
[ "$rc" = 1 ] || fail "nothing held gave $rc"
key $B >&3
rc=0; "$W/menu" held || rc=$?
[ "$rc" = 1 ] || fail "another button gave $rc"
key +$SELECT >&3
"$W/menu" held || fail "SELECT held was not seen"
BASSOS_INPUT="$W/nowhere"
rc=0; "$W/menu" held || rc=$?
[ "$rc" = 1 ] || fail "no buttons at all gave $rc"
echo "held OK"

pick first 0 . gone $A
pick current 0 Two Two $A
pick down 0 One . $DOWN $START
pick round 0 Two . $UP $A
pick over 0 . Two $DOWN $A
pick others 0 One . $B $SELECT $DOWN $B $A
pick power 3 "" . $DOWN $POWER
pick letgo 0 . . -$POWER $A
fresh idle
rc=0; BASSOS_MENU_IDLE=1 timeout 10 "$W/menu" choose "" . . First One One > "$M/out" || rc=$?
[ "$rc" = 3 ] && [ ! -s "$M/out" ] || fail "nobody there gave $rc"
echo "choose OK"

look() {
	name=$1
	shift
	fresh "$name"
	rc=0
	BASSOS_MENU_IDLE=0.3 timeout 10 "$W/menu" choose "$@" || rc=$?
	[ "$rc" = 3 ] || fail "$name gave $rc"
}
lit() {
	python3 - "$M/fb" "$@" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
x0, y0, x1, y1 = map(int, sys.argv[2:])
print(sum(any(d[(y * 720 + x) * 4:(y * 720 + x) * 4 + 3]) for y in range(y0, y1) for x in range(x0, x1)))
PY
}
keep() {
	[ -z "${BASSOS_TEST_PICTURES:-}" ] || python3 - "$M/fb" "$BASSOS_TEST_PICTURES/$1.ppm" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
open(sys.argv[2], "wb").write(b"P6 720 720 255\n" + bytes(b for i in range(0, len(d), 4) for b in (d[i + 2], d[i + 1], d[i])))
PY
}
look plain "" One . First One "Example" Two "Another one"
[ "$(lit 0 0 720 150)" = 0 ] || fail "something was drawn at the top"
keep plain
look long "FIRST STOPPED THREE TIMES IN A ROW" b . First b "A name that goes on and on, well past the end of its own row" c "$(printf 'Caf\303\251')"
[ "$(lit 0 270 99 620)" = 0 ] && [ "$(lit 621 270 720 620)" = 0 ] || fail "a long name went past its row"
keep long
look many "" 7 1 One 2 Two 3 Three 4 Four 5 Five 6 Six 7 Seven 8 Eight 9 Nine
[ "$(lit 0 0 720 40)" = 0 ] || fail "a long list went off the screen"
keep many
echo "screen OK"

for bad in "" "choose" "choose x ." "choose x . a" "choose x . a A b" "hold"; do
	if eval "\"$W/menu\" $bad" 2>/dev/null; then fail "bassos-menu $bad should fail"; fi
done
echo "wrong calls OK"
