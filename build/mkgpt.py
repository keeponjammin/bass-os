#!/usr/bin/env python3
"""Write the card's partition table into an image that starts with dArkOS's
first 16 MiB, and print the layout as shell assignments.

    mkgpt.py IMAGE TOTAL_SECTORS

    1 uboot      16384-24575   as dArkOS has it
    2 resource   24576-32767   as dArkOS has it
    3 bootfs     128 MiB FAT   kernels, device trees, extlinux.conf
    4 rootfs     512 MiB       root slot a (ext4, read-only)
    7 rootfs_b   512 MiB       root slot b
    5 userdata   128 MiB       ext4, /data
    6 primary    the rest      FAT32, the games; grown at the first start

A computer shows only the last one: the others are marked hidden.
"""
import struct
import sys
import uuid
import zlib

SECTOR = 512
NUM_ENTRIES = 8
ENTRY_SIZE = 128
MIB = 2048  # sectors

UBOOT_TYPE = uuid.UUID("a60b0000-0000-4c7e-8000-015e00004db7")
RESOURCE_TYPE = uuid.UUID("d46e0000-0000-457f-8000-220d000030db")
BASIC_DATA = uuid.UUID("ebd0a0a2-b9e5-4433-87c0-68b6b72699c7")
LINUX_DATA = uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4")

HIDDEN = (1 << 62) | (1 << 63)
LEGACY_BOOTABLE = 1 << 2

# Fixed, so two builds of one version make the same image.
DISK_GUID = uuid.UUID("5b3a1f40-2c6e-4d39-9a0e-7f3b0c2d1e01")


def unique(n):
    return uuid.UUID(f"5b3a1f40-2c6e-4d39-9a0e-7f3b0c2d1e{n + 1:02x}")


def layout(total):
    boot_start = 32768
    boot_size = 128 * MIB
    slot = 512 * MIB
    root_start = boot_start + boot_size
    data_start = root_start + 2 * slot
    data_size = 128 * MIB
    primary_start = data_start + data_size
    last_usable = total - 4
    if last_usable < primary_start + 32 * MIB:
        sys.exit(f"mkgpt: {total} sectors is too small for the layout")
    return [
        ("uboot", UBOOT_TYPE, 16384, 24575, HIDDEN),
        ("resource", RESOURCE_TYPE, 24576, 32767, HIDDEN),
        ("bootfs", BASIC_DATA, boot_start, boot_start + boot_size - 1, HIDDEN | LEGACY_BOOTABLE),
        ("rootfs", LINUX_DATA, root_start, root_start + slot - 1, HIDDEN),
        ("userdata", LINUX_DATA, data_start, data_start + data_size - 1, HIDDEN),
        ("primary", BASIC_DATA, primary_start, last_usable, 0),
        ("rootfs_b", LINUX_DATA, root_start + slot, root_start + 2 * slot - 1, HIDDEN),
    ]


def entry(n, name, type_guid, start, end, attrs):
    raw = struct.pack(
        "<16s16sQQQ72s",
        type_guid.bytes_le,
        unique(n).bytes_le,
        start,
        end,
        attrs,
        name.encode("utf-16-le").ljust(72, b"\0"),
    )
    assert len(raw) == ENTRY_SIZE
    return raw


def header(my_lba, alt_lba, entries_lba, last_usable, table_crc):
    fields = [
        b"EFI PART",
        0x00010000,
        92,
        0,  # header CRC, filled below
        0,
        my_lba,
        alt_lba,
        4,  # first usable
        last_usable,
        DISK_GUID.bytes_le,
        entries_lba,
        NUM_ENTRIES,
        ENTRY_SIZE,
        table_crc,
    ]
    fmt = "<8sIIIIQQQQ16sQIII"
    raw = struct.pack(fmt, *fields)
    fields[3] = zlib.crc32(raw) & 0xFFFFFFFF
    raw = struct.pack(fmt, *fields)
    return raw.ljust(SECTOR, b"\0")


def protective_mbr(total):
    mbr = bytearray(SECTOR)
    size = min(total - 1, 0xFFFFFFFF)
    mbr[446:462] = struct.pack("<B3sB3sII", 0, b"\x00\x02\x00", 0xEE, b"\xff\xff\xff", 1, size)
    mbr[510:512] = b"\x55\xaa"
    return bytes(mbr)


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: mkgpt.py IMAGE TOTAL_SECTORS")
    path, total = sys.argv[1], int(sys.argv[2])
    parts = layout(total)
    table = b"".join(entry(i, *p) for i, p in enumerate(parts))
    table = table.ljust(NUM_ENTRIES * ENTRY_SIZE, b"\0")
    table_crc = zlib.crc32(table) & 0xFFFFFFFF
    last_usable = total - 4
    with open(path, "r+b") as f:
        # The loader starts at sector 64.
        f.seek(0)
        f.write(protective_mbr(total))
        f.write(header(1, total - 1, 2, last_usable, table_crc))
        f.write(table)
        f.write(b"\0" * (SECTOR * 34 - f.tell()))
        f.seek((total - 3) * SECTOR)
        f.write(table)
        f.write(header(total - 1, 1, total - 3, last_usable, table_crc))
    names = ["UBOOT", "RESOURCE", "BOOT", "ROOT", "DATA", "PRIMARY", "ROOT_B"]
    for name, (_, _, start, end, _) in zip(names, parts):
        print(f"{name}_START={start}")
        print(f"{name}_SECTORS={end - start + 1}")


if __name__ == "__main__":
    main()
