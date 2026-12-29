#!/usr/bin/env python3
"""Make an update that installs only from one other version, with only what
differs from it.

    mkdelta.py --from OLD.bassupd --to NEW.bassupd --out OUT.bassupd

It is a tar of the manifest, the ranges of 4 KiB chunks of the root that differ,
those chunks, and the kernel and device trees when they differ too.
bassos-update checks the result against the SHA-256 of the whole root.
"""
import argparse
import gzip
import hashlib
import io
import os
import sys
import tarfile
import tempfile

FULL = "bassos-rgb30-update/1"
DELTA = "bassos-rgb30-update/2"
CHUNK = 4096
BOOT = ("rk3566-rgb30-v1.dtb", "rk3566-rgb30-v2.dtb")


def die(msg):
    sys.exit(f"mkdelta: {msg}")


def member(name, size):
    info = tarfile.TarInfo(name)
    info.size = size
    info.mtime = 0
    info.mode = 0o644
    info.uid = info.gid = 0
    info.uname = info.gname = ""
    return info


def manifest_of(tar):
    text = tar.extractfile("manifest").read().decode("ascii")
    fields = dict(line.split("=", 1) for line in text.splitlines() if "=" in line)
    if fields.get("format") != FULL:
        die(f"{tar.name}: not a full update ({fields.get('format')!r})")
    return fields


def ranges_of(old, new, size, out):
    """Write the chunks of new that differ to out; return their ranges."""
    ranges = []
    for i in range(size // CHUNK):
        a = old.read(CHUNK)
        b = new.read(CHUNK)
        if len(a) != CHUNK or len(b) != CHUNK:
            die(f"a root ends at chunk {i}, before its rootfs-size")
        if a == b:
            continue
        out.write(b)
        if ranges and ranges[-1][0] + ranges[-1][1] == i:
            ranges[-1][1] += 1
        else:
            ranges.append([i, 1])
    return ranges


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--from", dest="old", required=True)
    ap.add_argument("--to", dest="new", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args(argv)

    with tarfile.open(a.old) as old_tar, tarfile.open(a.new) as new_tar:
        old_m, new_m = manifest_of(old_tar), manifest_of(new_tar)
        for key in ("target", "rootfs-size"):
            if old_m.get(key) != new_m.get(key):
                die(f"{key} differs: {old_m.get(key)} and {new_m.get(key)}")
        size = int(new_m["rootfs-size"])
        if size % CHUNK:
            die(f"rootfs-size {size} is not whole chunks")
        same_boot = all(old_m.get(k) == new_m.get(k) for k in
                        ("kernel", "kernel-sha256", "dtb-v1-sha256", "dtb-v2-sha256"))

        with tempfile.TemporaryDirectory() as tmp:
            chunks = os.path.join(tmp, "rootfs.chunks.gz")
            with gzip.open(old_tar.extractfile("rootfs.img.gz")) as old, \
                    gzip.open(new_tar.extractfile("rootfs.img.gz")) as new, \
                    open(chunks, "wb") as raw, \
                    gzip.GzipFile(filename="", mode="wb", compresslevel=9, fileobj=raw, mtime=0) as out:
                ranges = ranges_of(old, new, size, out)
            ranges_text = "".join(f"{s} {n}\n" for s, n in ranges).encode("ascii")
            changed = sum(n for _, n in ranges)

            manifest = dict(new_m)
            manifest["format"] = DELTA
            manifest["delta-from"] = old_m["rootfs-sha256"]
            manifest["delta-from-version"] = old_m["version"]
            manifest["chunk"] = str(CHUNK)
            manifest["boot-files"] = "base" if same_boot else "payload"
            order = ["format", "target", "version", "build", "rootfs-size", "rootfs-sha256",
                     "kernel", "kernel-sha256", "dtb-v1-sha256", "dtb-v2-sha256",
                     "delta-from", "delta-from-version", "chunk", "boot-files"]
            text = "".join(f"{k}={manifest[k]}\n" for k in order).encode("ascii")

            part = a.out + ".part"
            with open(part, "wb") as raw:
                with tarfile.open(fileobj=raw, mode="w", format=tarfile.USTAR_FORMAT) as tar:
                    tar.addfile(member("manifest", len(text)), io.BytesIO(text))
                    tar.addfile(member("rootfs.ranges", len(ranges_text)), io.BytesIO(ranges_text))
                    with open(chunks, "rb") as f:
                        tar.addfile(member("rootfs.chunks.gz", os.path.getsize(chunks)), f)
                    if not same_boot:
                        for name in (new_m["kernel"],) + BOOT:
                            info = new_tar.getmember(name)
                            tar.addfile(member(name, info.size), new_tar.extractfile(info))
            os.replace(part, a.out)

    h = hashlib.sha256()
    with open(a.out, "rb") as f:
        while chunk := f.read(1 << 20):
            h.update(chunk)
    digest = h.hexdigest()
    with open(a.out + ".sha256", "w") as f:
        f.write(f"{digest}  {os.path.basename(a.out)}\n")
    print(f"delta {os.path.basename(a.out)}: {os.path.getsize(a.out)} bytes, "
          f"{changed} of {size // CHUNK} chunks, boot files from the "
          f"{'running slot' if same_boot else 'payload'}, sha256 {digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
