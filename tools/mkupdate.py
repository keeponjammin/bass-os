#!/usr/bin/env python3
"""Make a system update (.bassupd) from the parts of an image.

It is a tar of the manifest, the root slot (gzip), the kernel and the two device
trees. bassos-update writes them into the slot that is not in use, checks each
against its SHA-256 in the manifest, and only then boots from it.
"""
import argparse
import gzip
import hashlib
import io
import os
import re
import sys
import tarfile
import tempfile

FORMAT = "bassos-rgb30-update/1"
TARGET = "rgb30"
CHUNK = 4 * 1024 * 1024
SLOT_BYTES = 512 * 1024 * 1024


def die(msg):
    sys.exit(f"mkupdate: {msg}")


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(CHUNK):
            h.update(chunk)
    return h.hexdigest()


def gzip_file(src, dst):
    with open(src, "rb") as fin, open(dst, "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", compresslevel=6, fileobj=raw, mtime=0) as gz:
            while chunk := fin.read(CHUNK):
                gz.write(chunk)


def member(name, size):
    info = tarfile.TarInfo(name)
    info.size = size
    info.mtime = 0
    info.mode = 0o644
    info.uid = info.gid = 0
    info.uname = info.gname = ""
    return info


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    for opt in ("rootfs", "kernel", "dtb-v1", "dtb-v2", "version", "build", "out"):
        ap.add_argument(f"--{opt}", required=True)
    a = ap.parse_args(argv)

    if not re.fullmatch(r"[0-9]+(\.[0-9]+){1,3}", a.version):
        die(f"version {a.version!r} is not plain dotted numbers")
    if not re.fullmatch(r"[0-9A-Za-z._+-]+", a.build or ""):
        die(f"build {a.build!r} is empty or has characters a manifest cannot carry")
    kernel = os.path.basename(a.kernel)
    if kernel not in ("Image", "Image.gz"):
        die(f"the kernel must be called Image or Image.gz, not {kernel}")
    rootfs_size = os.path.getsize(a.rootfs)
    if rootfs_size == 0 or rootfs_size > SLOT_BYTES or rootfs_size % (1024 * 1024):
        die(f"the root is {rootfs_size} bytes; a slot holds {SLOT_BYTES}, in whole MiB")
    with open(a.rootfs, "rb") as f:
        f.seek(1024 + 0x38)
        if f.read(2) != b"\x53\xef":
            die(f"{a.rootfs} is not an ext4 filesystem")

    manifest = "".join(f"{k}={v}\n" for k, v in [
        ("format", FORMAT),
        ("target", TARGET),
        ("version", a.version),
        ("build", a.build),
        ("rootfs-size", rootfs_size),
        ("rootfs-sha256", sha256_file(a.rootfs)),
        ("kernel", kernel),
        ("kernel-sha256", sha256_file(a.kernel)),
        ("dtb-v1-sha256", sha256_file(a.dtb_v1)),
        ("dtb-v2-sha256", sha256_file(a.dtb_v2)),
    ]).encode("ascii")

    with tempfile.TemporaryDirectory() as tmp:
        gz = os.path.join(tmp, "rootfs.img.gz")
        gzip_file(a.rootfs, gz)
        part = a.out + ".part"
        with open(part, "wb") as raw:
            with tarfile.open(fileobj=raw, mode="w", format=tarfile.USTAR_FORMAT) as tar:
                tar.addfile(member("manifest", len(manifest)), io.BytesIO(manifest))
                for name, path in [
                    ("rootfs.img.gz", gz),
                    (kernel, a.kernel),
                    ("rk3566-rgb30-v1.dtb", a.dtb_v1),
                    ("rk3566-rgb30-v2.dtb", a.dtb_v2),
                ]:
                    with open(path, "rb") as f:
                        tar.addfile(member(name, os.path.getsize(path)), f)
        os.replace(part, a.out)

    digest = sha256_file(a.out)
    with open(a.out + ".sha256", "w") as f:
        f.write(f"{digest}  {os.path.basename(a.out)}\n")
    print(f"update {os.path.basename(a.out)}: {os.path.getsize(a.out)} bytes, sha256 {digest}")
    sys.stdout.write(manifest.decode())
    return 0


if __name__ == "__main__":
    sys.exit(main())
