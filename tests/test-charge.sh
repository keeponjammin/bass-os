#!/bin/sh
# src/charge.c and bassos-off, against a fake /sys and pipes for the buttons.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

"${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$W/charge" "$here/src/charge.c"

due() {
	rc=0
	said="$(BASSOS_CHARGE_PMIC="$2" "$W/charge" due)" || rc=$?
	[ "$rc" = "$1" ] || fail "due with $2 gave $rc ($said)"
	case "$said" in "$3"*) ;; *) fail "due with $2 said $said" ;; esac
}
due 0 "40 08 40 0" "the cable, cable in"
due 1 "80 08 40 0" "the power button, cable in"
due 1 "80 08 00 0" "the power button, cable out"
due 1 "c0 08 40 0" "the power button"
due 1 "40 08 40 42415353" "a restart, cable in"
due 1 "40 08 00 0" "the cable, cable out"
due 1 "20 08 40 0" "something else"
due 0 "40 08 40 12345678" "the cable"
due 2 "40" ""
echo "due OK"

printf '#!/bin/sh\necho "$*" >> "$BASSOS_TEST_DRAWN"\n' > "$W/splash"
chmod +x "$W/splash"
fresh() {
	M="$W/$1"
	mkdir -p "$M/sys/class/power_supply/battery" "$M/sys/class/power_supply/usb" \
		"$M/sys/class/power_supply/ac" "$M/sys/class/backlight/backlight" "$M/in"
	echo "$3" > "$M/sys/class/power_supply/battery/capacity"
	echo 0 > "$M/sys/class/power_supply/ac/online"
	echo "$2" > "$M/sys/class/power_supply/usb/online"
	echo 255 > "$M/sys/class/backlight/backlight/max_brightness"
	echo 200 > "$M/sys/class/backlight/backlight/brightness"
	mkfifo "$M/in/event0"
	: > "$M/drawn"
}
start() {
	rc=0
	BASSOS_SYS="$M/sys" BASSOS_INPUT="$M/in" BASSOS_SPLASH="$W/splash" BASSOS_TEST_DRAWN="$M/drawn" \
		BASSOS_CHARGE_LIT=2 timeout 30 "$W/charge" wait || rc=$?
	echo "$rc" > "$M/rc"
}
light() { cat "$M/sys/class/backlight/backlight/brightness"; }
key() { python3 -c "import struct,sys; sys.stdout.buffer.write(struct.pack('llHHi',0,0,1,$1,$2))"; }

buttons() {
	fresh buttons 1 57
	start &
	exec 3> "$M/in/event0"
	sleep 1
	[ "$(light)" = 90 ] || fail "the screen should be lit first: $(light)"
	[ "$(cat "$M/drawn")" = "--battery 57" ] || fail "drew: $(cat "$M/drawn")"
	sleep 2
	[ "$(light)" = 0 ] || fail "the screen should go dark: $(light)"
	echo 58 > "$M/sys/class/power_supply/battery/capacity"
	sleep 1.5
	[ "$(wc -l < "$M/drawn")" = 1 ] || fail "drew in the dark"
	key 304 1 >&3
	sleep 1
	[ "$(light)" = 90 ] || fail "a button should light the screen"
	[ "$(tail -n1 "$M/drawn")" = "--battery 58" ] || fail "the new percentage was not drawn"
	key 116 0 >&3
	sleep 0.7
	[ ! -e "$M/rc" ] || fail "a release alone started it"
	key 116 1 >&3
	sleep 0.7
	[ ! -e "$M/rc" ] || fail "it started before the button was let go"
	key 116 0 >&3
	wait
	[ "$(cat "$M/rc")" = 0 ] || fail "the power button gave $(cat "$M/rc")"
	[ "$(light)" = 200 ] || fail "the light should be back as it was: $(light)"
	echo "buttons OK"
}
cable() {
	fresh cable 1 80
	start &
	sleep 1
	echo 0 > "$M/sys/class/power_supply/usb/online"
	sleep 1.5
	echo 1 > "$M/sys/class/power_supply/ac/online"
	sleep 4
	[ ! -e "$M/rc" ] || fail "a cable out for a moment ended it"
	echo 0 > "$M/sys/class/power_supply/ac/online"
	sleep 5
	[ "$(cat "$M/rc")" = 3 ] || fail "the cable out gave $(cat "$M/rc")"
	[ "$(light)" = 0 ] || fail "switching off should be dark"
	wait
	echo "cable OK"
}
late() {
	fresh late 0 80
	start &
	sleep 8
	[ ! -e "$M/rc" ] || fail "it did not wait for the charger's driver"
	echo 1 > "$M/sys/class/power_supply/usb/online"
	sleep 9
	[ ! -e "$M/rc" ] || fail "a cable seen late was not seen"
	echo 0 > "$M/sys/class/power_supply/usb/online"
	wait
	[ "$(cat "$M/rc")" = 3 ] || fail "late gave $(cat "$M/rc")"
	echo "late cable OK"
}
nothing() {
	fresh nothing 0 80
	rm -rf "$M/sys/class/power_supply"
	start
	[ "$(cat "$M/rc")" = 1 ] || fail "without a charger's driver it gave $(cat "$M/rc")"
	echo "no charger OK"
}
jobs=
for t in buttons cable late nothing; do
	"$t" &
	jobs="$jobs $!"
done
for j in $jobs; do wait "$j" || exit 1; done

fresh off 1 80
printf '#!/bin/sh\necho off > "%s/off"\n' "$M" > "$M/poweroff"
chmod +x "$M/poweroff"
off() { BASSOS_SYS="$M/sys" BASSOS_CHARGING="$M/charging" BASSOS_CHARGE="$W/charge" BASSOS_POWEROFF="$M/poweroff" \
	sh "$here/overlay/usr/sbin/bassos-off"; }
off
[ -e "$M/charging" ] && [ ! -e "$M/off" ] || fail "on the cable it should go to the charging screen"
rm "$M/charging"
echo 0 > "$M/sys/class/power_supply/usb/online"
off
[ ! -e "$M/charging" ] && [ -e "$M/off" ] || fail "without a cable it should switch off"
echo "bassos-off OK"
