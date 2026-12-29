#!/bin/sh
# expand-storage on a loop device: a new card is formatted, a used one never.
# Needs root and mkfs.vfat.
set -eu

HERE="$(cd "$(dirname "$0")/.." && pwd)"
[ "$(id -u)" = 0 ] || { echo "test-expand-storage: needs root" >&2; exit 2; }
T="$(mktemp -d)"
LOOP=
cleanup() {
	umount "$T/m" 2>/dev/null || :
	[ -z "$LOOP" ] || losetup -d "$LOOP" 2>/dev/null || :
	rm -rf "$T"
}
trap cleanup EXIT HUP INT TERM
fail() { echo "FAIL: $*" >&2; exit 1; }
mkdir "$T/m"
printf '#!/bin/sh\nexit "$(cat "%s/says")"\n' "$T" > "$T/gptgrow"
chmod 755 "$T/gptgrow"

card() {
	umount "$T/m" 2>/dev/null || :
	[ -z "$LOOP" ] || losetup -d "$LOOP"
	rm -f "$T/img" "$T/pending"
	truncate -s "$1M" "$T/img"
	mkfs.vfat -F 32 "$T/img" >/dev/null
	LOOP="$(losetup -f --show "$T/img")"
	mount -t vfat "$LOOP" "$T/m"
	echo game > "$T/m/game.gb"
	umount "$T/m"
}
start() {
	echo "$1" > "$T/says"
	BASSOS_DISK="$LOOP" BASSOS_CARD="$LOOP" BASSOS_PENDING="$T/pending" BASSOS_GPTGROW="$T/gptgrow" \
		BASSOS_SHARE="$HERE/overlay/usr/share/bassos" sh "$HERE/overlay/usr/sbin/expand-storage" || :
	mount -t vfat "$LOOP" "$T/m"
	game=gone new=no
	[ ! -f "$T/m/game.gb" ] || game=kept
	[ ! -d "$T/m/Games" ] || new=yes
	umount "$T/m"
}
is() { [ "$game $new" = "$1" ] || fail "$2: game $game, new $new"; }

card 64; start 0
is "gone yes" "a new card"
[ ! -e "$T/pending" ] || fail "a new card would be formatted again"
card 64; start 1
is "kept no" "a card gptgrow has nothing to do on"
[ ! -e "$T/pending" ] || fail "the next start would format it"
card 64; start 2
is "kept no" "a card gptgrow does not trust"
[ ! -e "$T/pending" ] || fail "the next start would format it after all"
card 200; start 0
is "kept no" "a used card copied to a larger one"
card 200; : > "$T/pending"; start 1
is "gone yes" "a first start that was cut short"
[ ! -e "$T/pending" ] || fail "a finished first start is still pending"
echo "test-expand-storage: all passed"
