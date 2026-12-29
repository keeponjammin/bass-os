#!/bin/sh
# src/boottime.c.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

"${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$W/boottime" "$here/src/boottime.c"
for bad in "" x 1.2x -1 nan inf; do
	if "$W/boottime" "$bad" >/dev/null 2>&1; then fail "took '$bad' for an uptime"; fi
done
if "$W/boottime" >/dev/null 2>&1; then fail "ran without an uptime"; fi

if said="$("$W/boottime" 1.29)"; then
	echo "$said" | awk '
		!/^[0-9]+\.[0-9][0-9] s before Linux, [0-9]+\.[0-9][0-9] s to the frontend$/ { exit 1 }
		{ d = $5 - $1 - 1.29; exit !(d > -0.011 && d < 0.011) }' || fail "said: $said"
else
	[ -z "$said" ] || fail "failed, but said: $said"
fi
echo "bassos-boottime OK"
