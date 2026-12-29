#!/usr/bin/env python3
"""Wrap an LZ4-compressed kernel (lz4 -12 -B7 -BI) so that U-Boot unpacks it.

    mkuimage.py --image Image --lz4 Image.lz4 --out OUT

U-Boot starts a bare Image with booti, which takes nothing compressed; a legacy
uImage goes to bootm, which does. What is checked here would otherwise be a
black screen: a frame U-Boot can read, and nothing overlapping in memory.
"""
import argparse
import binascii
import struct
import sys

# Where U-Boot reads the file: with and without OP-TEE.
READ_AT = (0x00280000, 0x00A80000)
# Where the kernel is unpacked and runs: 2 MiB aligned, above the file.
LOAD = 0x02000000
# OP-TEE's place; the device tree is above it.
LIMIT = 0x08400000
# U-Boot unpacks at most this much (CONFIG_SYS_BOOTM_LEN).
BOOTM_LEN = 64 << 20

IH_MAGIC = 0x27051956
IH_OS_LINUX, IH_ARCH_ARM64, IH_TYPE_KERNEL, IH_COMP_LZ4 = 5, 22, 2, 5


def die(msg):
    sys.exit(f"mkuimage: {msg}")


def check_image(image):
    if len(image) < 64 or image[56:60] != b"ARMd":
        die("not an arm64 Image")
    text_offset, image_size, flags = struct.unpack_from("<3Q", image, 8)
    if text_offset != 0 or not flags & 8:
        die(f"text_offset {text_offset:#x}, flags {flags:#x}: this kernel does not run at any 2 MiB")
    if len(image) > BOOTM_LEN:
        die(f"the kernel is {len(image)} bytes, more than U-Boot unpacks ({BOOTM_LEN})")
    if LOAD + max(image_size, len(image)) > LIMIT:
        die(f"the kernel takes {image_size:#x} bytes from {LOAD:#x}, past {LIMIT:#x}")


def check_frame(lz4):
    if len(lz4) < 15 or lz4[:4] != b"\x04\x22\x4d\x18":
        die("not an LZ4 frame")
    flags, block = lz4[4], lz4[5]
    if flags >> 6 != 1 or not flags & 0x20 or flags & 0x03 or block & 0x8F:
        die(f"LZ4 frame flags {flags:#x} {block:#x}: U-Boot takes independent blocks (lz4 -BI) and no dictionary")


def uimage(lz4, name):
    fields = [IH_MAGIC, 0, 0, len(lz4), LOAD, LOAD, binascii.crc32(lz4),
              IH_OS_LINUX, IH_ARCH_ARM64, IH_TYPE_KERNEL, IH_COMP_LZ4, name.encode("ascii")]
    fields[1] = binascii.crc32(struct.pack(">7I4B32s", *fields))
    return struct.pack(">7I4B32s", *fields) + lz4


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    for opt in ("image", "lz4", "out"):
        ap.add_argument(f"--{opt}", required=True)
    a = ap.parse_args(argv)
    with open(a.image, "rb") as f:
        image = f.read()
    with open(a.lz4, "rb") as f:
        lz4 = f.read()
    check_image(image)
    check_frame(lz4)
    out = uimage(lz4, "Bass OS kernel, LZ4")
    if max(READ_AT) + len(out) > LOAD:
        die(f"the file is {len(out)} bytes: read at {max(READ_AT):#x} it runs into the kernel at {LOAD:#x}")
    with open(a.out, "wb") as f:
        f.write(out)
    print(f"uImage: {len(image)} bytes of kernel in {len(out)} ({len(out) * 100 // len(image)} %), unpacked to {LOAD:#x}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
