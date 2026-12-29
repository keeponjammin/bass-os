#!/bin/sh
# tools/mkuimage.py.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
make() { python3 "$here/tools/mkuimage.py" --image "$1" --lz4 "$2" --out "$W/out"; }
refused() { # what it is, image, lz4
	rm -f "$W/out"
	if make "$2" "$3" >/dev/null 2>&1; then fail "$1 was taken"; fi
	[ ! -e "$W/out" ] || fail "$1 left a file"
}

python3 - "$W" <<'PY'
import struct, sys
w = sys.argv[1]
def image(name, offset=0, size=0x1800000, flags=0xa, magic=b"ARMd", body=b"kernel " * 20000):
    open(f"{w}/{name}", "wb").write(struct.pack("<2I6Q4sI", 0, 0, offset, size, flags, 0, 0, 0, magic, 0) + body)
def frame(name, flags=0x64, block=0x70, data=b"x" * 1000, magic=0x184D2204):
    open(f"{w}/{name}", "wb").write(struct.pack("<I3B", magic, flags, block, 0)
        + struct.pack("<I", len(data) | 1 << 31) + data + bytes(4))
image("good"); frame("good.lz4")
image("notarm", magic=b"MZ\0\0"); image("offset", offset=0x80000)
image("fixed", flags=2); image("big", size=0x6500000)
frame("linked", flags=0x44); frame("dict", flags=0x65); frame("gzip", magic=0x00088b1f)
frame("long", data=bytes(24 << 20))
PY

make "$W/good" "$W/good.lz4" >/dev/null || fail "a good kernel was refused"
python3 - "$W/out" "$W/good.lz4" <<'PY' || fail "the header"
import binascii, struct, sys
out, lz4 = (open(p, "rb").read() for p in sys.argv[1:])
magic, hcrc, _, size, load, entry, dcrc, os_, arch, type_, comp = struct.unpack(">7I4B", out[:32])
assert out[64:] == lz4 and size == len(lz4)
assert (magic, os_, arch, type_, comp) == (0x27051956, 5, 22, 2, 5)
assert load == entry == 0x02000000
assert dcrc == binascii.crc32(lz4)
assert hcrc == binascii.crc32(out[:4] + bytes(4) + out[8:64])
PY
refused "a file that is no arm64 kernel" "$W/notarm" "$W/good.lz4"
refused "a kernel with a text offset" "$W/offset" "$W/good.lz4"
refused "a kernel bound to the start of RAM" "$W/fixed" "$W/good.lz4"
refused "a kernel that reaches OP-TEE's memory" "$W/big" "$W/good.lz4"
refused "an LZ4 frame with linked blocks" "$W/good" "$W/linked"
refused "an LZ4 frame with a dictionary" "$W/good" "$W/dict"
refused "a gzip file" "$W/good" "$W/gzip"
refused "a file that runs into the unpacked kernel" "$W/good" "$W/long"

if command -v lz4 >/dev/null 2>&1; then
	lz4 -12 -B7 -BI -c -q "$W/good" > "$W/real.lz4"
	make "$W/good" "$W/real.lz4" >/dev/null || fail "lz4's own frame was refused"
	tail -c +65 "$W/out" | lz4 -dc -q | cmp -s - "$W/good" || fail "the kernel does not come back out"
fi
echo "mkuimage OK"
