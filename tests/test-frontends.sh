#!/bin/sh
# Which frontend starts, and bassos-frontend.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
SH="${BASSOS_TEST_SH:-sh}"

export BASSOS_SHARE="$here/overlay/usr/share/bassos" BASSOS_SDCARD="$W/card" BASSOS_WHOLE_CARD="$W/whole" \
	BASSOS_CHOICE="$W/choice" BASSOS_RUN="$W/run" BASSOS_MENU="$W/menu" W
mkdir -p "$W/card" "$W/run"
cat > "$W/menu" <<'MENU'
#!/bin/sh
if [ "$1" = held ]; then echo held >> "$W/asked"; [ -e "$W/held" ]; exit; fi
shift
printf '%s|' "$@" >> "$W/asked"
echo >> "$W/asked"
[ ! -s "$W/answer" ] || cat "$W/answer"
exit "$(cat "$W/code")"
MENU
chmod +x "$W/menu"

cat > "$W/session" <<'SESSION'
. "$BASSOS_SHARE/lib.sh"
. "$BASSOS_SHARE/frontends.sh"
LOG=$W/log
card_root
frontend_count_ends "$2"
set -- "$1"
for d in "$CARD_ROOT" "$CARD_ROOT"/Frontends/*; do
	! frontend_about "$d" || set -- "$@" "$KEY" "$NAME"
done
[ "$#" -gt 1 ] || { echo NONE; exit; }
frontend_pick "$@" || { echo OFF; exit; }
frontend_starts_now "$UP"
echo "$PICK"
SESSION
UP=1000
export UP
start() {
	: > "$W/asked"
	got="$($SH "$W/session" "${2:-}" "$UP.25")"
	[ "$got" = "$1" ] || fail "started '$got', not '$1' ($(cat "$W/asked"))"
	UP=$((UP + 60))
}
asked() { [ "$(cat "$W/asked")" = "$1" ] || fail "the menu was asked '$(cat "$W/asked")', not '$1'"; }
answer() { printf '%s' "$2" > "$W/answer"; echo "$1" > "$W/code"; }
put() { mkdir -p "$1/System"; : > "$1/System/launch_frontend.sh"; }
answer 1 ""

start NONE
mkdir -p "$W/card/System" "$W/card/Frontends/Empty"
start NONE
put "$W/card"
echo name=First > "$W/card/System/frontend.conf"
start . 1
asked ""
[ ! -e "$W/choice" ] || fail "a card with one frontend at its top got a choice"
echo "one frontend OK"

put "$W/card/Frontends/One Two"
answer 0 "One Two"
start "One Two" 1
asked "|.|.|First|One Two|One Two|"
start "One Two"
asked ""
start "One Two" 1
asked held
: > "$W/held"
answer 0 .
start . 1
asked "held
|One Two|.|First|One Two|One Two|"
rm "$W/held"
: > "$W/held"
answer 1 ""
start . 1
answer 3 ""
start OFF 1
rm "$W/held"
echo "two frontends OK"

put "$W/card/Frontends/Third"
printf 'name=Number three\r\nready=signal' > "$W/card/Frontends/Third/System/frontend.conf"
answer 0 Third
start Third
asked "|.|.|First|One Two|One Two|Third|Number three|"
rm -r "$W/card/Frontends/One Two"
start Third
asked ""
rm -r "$W/card/Frontends/Third"
put "$W/card/Frontends/Fourth"
answer 0 Fourth
start Fourth
asked "|.|.|First|Fourth|Fourth|"
rm -r "$W/card/System"
start Fourth 1
asked ""
[ "$(cat "$W/choice")" = "Fourth
1" ] || fail "one left: $(cat "$W/choice")"
put "$W/card"
answer 0 .
start .
asked "|Fourth|.|On the card itself|Fourth|Fourth|"
echo "coming and going OK"

quick() { UP=$((UP - 55)); start "$@"; }
quick .
quick .
start .
asked ""
quick .
quick .
asked ""
answer 0 Fourth
quick Fourth
asked "On the card itself KEEPS STOPPING|.|.|On the card itself|Fourth|Fourth|"
quick Fourth
asked ""
echo "one that keeps ending OK"

mv "$W/card" "$W/whole"
mkdir "$W/card"
ask() { $SH "$here/overlay/usr/sbin/bassos-frontend" "$@"; }
[ "$(ask list)" = ".	On the card itself
Fourth	Fourth" ] || fail "list: $(ask list)"
echo Fourth > "$W/run/bassos-frontend"
[ "$(ask current)" = Fourth ] || fail current
ask set .
start .
asked ""
if ask set Nothing 2>/dev/null; then fail "set took a frontend that is not there"; fi
if ask 2>/dev/null; then fail "no command should fail"; fi
ask menu
start Fourth
asked "|.|.|On the card itself|Fourth|Fourth|"
start Fourth
asked ""
echo "bassos-frontend OK"
