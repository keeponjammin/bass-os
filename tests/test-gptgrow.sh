#!/bin/sh
# src/gptgrow.c on an image from build/mkgpt.py.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

"${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$W/gptgrow" "$here/src/gptgrow.c"
SECTORS=$(((16 + 128 + 1024 + 128 + 64 + 1) * 2048))
truncate -s $((SECTORS * 512)) "$W/card.img"
python3 "$here/build/mkgpt.py" "$W/card.img" "$SECTORS" >/dev/null
truncate -s 4G "$W/card.img"

table() {
	python3 - "$1" <<'EOF'
import struct, sys, zlib
f = open(sys.argv[1], "rb"); data = f.read(); total = len(data) // 512
def header(lba):
    h = bytearray(data[lba * 512:lba * 512 + 92])
    assert h[:8] == b"EFI PART", f"no header at {lba}"
    crc = struct.unpack_from("<I", h, 16)[0]; h[16:20] = b"\0" * 4
    assert zlib.crc32(bytes(h)) == crc, f"header CRC at {lba}"
    return struct.unpack_from("<QQQQ16sQII", h, 24)
mine, other, first, last, _, entries, n, size = header(1)
bmine, bother, _, blast, _, bentries, _, _ = header(total - 1)
assert (mine, other, bmine, bother) == (1, total - 1, total - 1, 1), "header locations"
assert last == blast == total - 4 and bentries == total - 3, "last usable / backup entries"
t = data[entries * 512:entries * 512 + n * size]
assert t == data[bentries * 512:bentries * 512 + n * size], "backup entries differ"
assert zlib.crc32(t) == struct.unpack_from("<I", data, 512 + 88)[0], "entries CRC"
assert struct.unpack_from("<I", data, 458)[0] == min(total - 1, 0xFFFFFFFF), "protective MBR size"
ends = [struct.unpack_from("<QQ", t, i * 128 + 32) for i in range(8)]
print(" ".join(f"{s}-{e}" for s, e in ends))
EOF
}

before="$(python3 - "$W/card.img" <<'EOF'
import struct, sys
d = open(sys.argv[1], "rb").read(512 * 6)
t = d[1024:2048]
print(" ".join("%d-%d" % struct.unpack_from("<QQ", t, i * 128 + 32) for i in range(8)))
EOF
)"
"$W/gptgrow" "$W/card.img" >/dev/null || fail "a smaller table should grow"
after="$(table "$W/card.img")" || fail "the grown table does not check out"
last=$((4 * 1024 * 1024 * 2 - 4))
i=0
for b in $before; do
	i=$((i + 1))
	a="$(echo "$after" | cut -d' ' -f"$i")"
	if [ "$i" = 6 ]; then
		[ "$a" = "${b%-*}-$last" ] || fail "p6 is $a, not ${b%-*}-$last"
	else
		[ "$a" = "$b" ] || fail "p$i moved: $b -> $a"
	fi
done
echo "gptgrow: p6 grows to the end, the rest stays"

set +e
"$W/gptgrow" "$W/card.img" >/dev/null; rc=$?
set -e
[ "$rc" = 1 ] || fail "a second run should say 1, said $rc"

truncate -s 8G "$W/card.img"
printf '\377' | dd of="$W/card.img" bs=1 seek=$((512 + 16)) conv=notrunc 2>/dev/null
cp "$W/card.img" "$W/bad.img"
set +e
"$W/gptgrow" "$W/card.img" 2>/dev/null; rc=$?
set -e
[ "$rc" = 2 ] || fail "a bad header CRC should say 2, said $rc"
cmp -s "$W/card.img" "$W/bad.img" || fail "a bad table was written to"
echo "gptgrow: an untrusted table is left alone"
