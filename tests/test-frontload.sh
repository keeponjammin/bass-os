#!/bin/sh
# tools/frontload.py, and that src/mounts.c builds without a warning.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
CC="${CC:-cc}"

"$CC" -O2 -Wall -Wextra -Werror -o "$W/mounts" "$here/src/mounts.c"

{
	echo '#include <string.h>'
	echo 'static char empty[70000]; int count = 5;'
	i=0
	while [ $i -lt 300 ]; do
		echo "__attribute__((aligned(4096))) int f$i(int x) { return x * $((i + 3)) + count; }"
		i=$((i + 1))
	done
	echo 'int (*const table[])(int) = {'
	i=0; while [ $i -lt 300 ]; do echo "f$i,"; i=$((i + 1)); done
	echo '}; static const char text[20000] = "said";'
	echo 'int sum(void) { int i, n = 0; for (i = 0; i < 300; i++) n += table[i](i); memset(empty, 1, sizeof(empty)); return n + empty[69999] + text[0]; }'
} > "$W/lib.c"
printf '#include <stdio.h>\nint sum(void);\nint main(void) { printf("%%d\\n", sum()); return 0; }\n' > "$W/main.c"
"$CC" -shared -fPIC -O1 -o "$W/libt.so" "$W/lib.c"
"$CC" -o "$W/main" "$W/main.c" -L"$W" -lt
want="$(LD_LIBRARY_PATH="$W" "$W/main")"
size="$(wc -c < "$W/libt.so" | tr -d ' ')"
printf '/x/libt.so\t%s\t20\t3\n/x/libt.so\t%s\t90\t1\n/x/other.so\t1\t0\t1\n' "$size" "$size" > "$W/list"
mkdir "$W/new"
for gap in 0 2 100; do
	front="$(python3 -I "$here/tools/frontload.py" "$W/libt.so" "$W/list" libt.so "$W/new/libt.so" "$gap" 2>/dev/null)"
	[ "$front" -ge 5 ] || fail "gap $gap: only $front pages at the front"
	[ "$(LD_LIBRARY_PATH="$W/new" "$W/main")" = "$want" ] || fail "gap $gap: the library does something else"
done
python3 -I "$here/tools/frontload.py" "$W/libt.so" "$W/list" libt.so "$W/new/libt.so" 0 >/dev/null 2>&1
python3 -I - "$W/libt.so" "$W/new/libt.so" <<'P' || fail "the asked-for pages are not at the front"
import sys
a, b = (open(p, 'rb').read() for p in sys.argv[1:])
at = b.index(a[20 * 4096:23 * 4096]), b.index(a[90 * 4096:91 * 4096])
sys.exit(not all(x % 4096 == 0 and x < 8 * 4096 for x in at))
P
printf '/x/libt.so\t%s\t20\t3\n' "$((size + 1))" > "$W/list"
if python3 -I "$here/tools/frontload.py" "$W/libt.so" "$W/list" libt.so "$W/no" 2>/dev/null; then
	fail "a list for another version should be refused"
fi
echo "frontload OK"
