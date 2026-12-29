#!/bin/sh
# src/preload.c, and the list in the image.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
tab="$(printf '\t')"

"${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$W/preload" "$here/src/preload.c"
P="$W/preload"

head -c 1228800 /dev/urandom > "$W/lib"
sync
printf '%s\t1228800\t10\t10\n%s\t1228800\t100\t130\n' "$W/lib" "$W/lib" > "$W/list"
"$P" "$W/list" || fail "a good list should read"
said="$("$P" -r "$W/lib")"
[ -n "$said" ] || fail "-r listed nothing of a file just read"
echo "$said" | while IFS="$tab" read -r path size first pages; do
	[ "$path" = "$W/lib" ] && [ "$size" = 1228800 ] || fail "-r line: $path $size"
	[ "$first" -ge 0 ] && [ "$pages" -ge 1 ] && [ $((first + pages)) -le 300 ] \
		|| fail "-r range outside the file: $first $pages"
done
echo "$said" > "$W/again"
"$P" "$W/again" || fail "-r's own output should read as a list"

{
	echo "# a comment"
	echo "not a line"
	printf '%s\tx\ty\tz\n' "$W/lib"
	printf '%s\t4096\t0\t1\n' "$W/missing"
	printf '%s\t999\t0\t300\n' "$W/lib"
	printf '%s\t1228800\t290\t5000\n' "$W/lib"
	printf '%s\t1228800\t0\t3\n' "$W/lib"
} > "$W/odd"
"$P" "$W/odd" || fail "an odd list should still end well"
: > "$W/empty"
"$P" "$W/empty" || fail "an empty list should end well"
if "$P" "$W/no-such-list" 2>/dev/null; then fail "a missing list should say so"; fi
if "$P" 2>/dev/null; then fail "no arguments should fail"; fi

cached() { "$P" -r "$W/lib" | awk -F"$tab" '{ n += $4 } END { print n + 0 }'; }
for kb in 8 64 512 4096; do
	dd if="$W/lib" iflag=nocache count=0 status=none 2>/dev/null || break
	[ "$(cached)" = 0 ] || break # a filesystem that keeps it cached: no telling
	"$P" -w "$kb" "$W/list" || fail "-w $kb should read"
	[ "$(cached)" -ge 140 ] || fail "-w $kb read $(cached) of 140 pages"
done
for bad in 0 4 x 12k -5 ""; do
	if "$P" -w "$bad" "$W/list" 2>/dev/null; then fail "-w '$bad' should be refused"; fi
done
if "$P" -w 512 2>/dev/null; then fail "-w without a list should fail"; fi
if "$P" -r "$W/missing" >/dev/null 2>&1; then fail "-r of a missing file should fail"; fi
echo "bassos-preload OK"

L="$here/overlay/usr/share/bassos/preload.list"
[ -s "$L" ] || fail "no preload.list in the overlay"
n=0
while IFS="$tab" read -r path size first pages rest; do
	case "$path" in '#'*|'') continue;; esac
	n=$((n + 1))
	[ -z "$rest" ] || fail "line $n has more than four fields"
	case "$path" in /usr/lib/*|/lib/*) ;; *) fail "line $n: $path is not a library of the root";; esac
	case "$size$first$pages" in *[!0-9]*|'') fail "line $n: not numbers";; esac
	[ "$pages" -ge 1 ] && [ $(((first + pages - 1) * 4096)) -lt "$size" ] \
		|| fail "line $n: range $first+$pages outside $size bytes"
done < "$L"
[ "$n" -ge 1 ] || fail "preload.list has no lines"
echo "preload.list OK ($n ranges)"

R="$here/overlay/etc/init.d/rcS"
line() { grep -n "$1" "$R" | head -n 1 | cut -d: -f1; }
run="$(line 'tmpfs /run ')"; mark="$(line ': > /run/bassos-preload.running')"
read_="$(line '/usr/bin/bassos-preload /usr/share/bassos/preload.list$')"
gone="$(line 'rm -f /run/bassos-preload.running')"
[ -n "$run" ] && [ -n "$mark" ] && [ -n "$read_" ] && [ -n "$gone" ] || fail "rcS: the preload is not all there"
[ "$run" -lt "$mark" ] && [ "$mark" -lt "$read_" ] && [ "$read_" -lt "$gone" ] \
	|| fail "rcS: /run, the mark, the reading and the mark's end are out of order"
[ "$(grep -c 'tmpfs /run ' "$R")" = 1 ] || fail "rcS mounts /run more than once"
echo "rcS preload OK"
