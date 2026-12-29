#!/usr/bin/env python3
"""Pick the files of the root out of dArkOS's root filesystem.

    harvest.py ROOT LIST OUT.tar

Every program and library in LIST brings the libraries it needs, and every
symlink on the way, and every package its copyright file. Nothing from ROOT
runs. A path or library that is missing is an error.
"""
import glob
import os
import struct
import sys
import tarfile

LIB_DIRS = ["usr/lib/aarch64-linux-gnu", "usr/lib", "lib/aarch64-linux-gnu", "lib"]


def die(message):
    sys.exit(f"harvest: {message}")


def needed(path):
    """The libraries an arm64 ELF names; none for any other file."""
    with open(path, "rb") as f:
        head = f.read(64)
        if len(head) < 64 or head[:4] != b"\x7fELF" or head[4] != 2 or head[5] != 1:
            return []
        shoff, = struct.unpack_from("<Q", head, 0x28)
        shentsize, shnum = struct.unpack_from("<HH", head, 0x3A)
        sections = []
        for i in range(shnum):
            f.seek(shoff + i * shentsize)
            sh = f.read(64)
            if len(sh) < 64:
                return []
            sections.append(struct.unpack_from("<IIQQQQIIQQ", sh))
        names = []
        for (_, kind, _, _, offset, size, link, _, _, entsize) in sections:
            if kind != 6:  # SHT_DYNAMIC
                continue
            strtab = sections[link]
            f.seek(strtab[4])
            strings = f.read(strtab[5])
            f.seek(offset)
            data = f.read(size)
            for at in range(0, len(data), entsize or 16):
                tag, value = struct.unpack_from("<qQ", data, at)
                if tag == 0:
                    break
                if tag == 1:  # DT_NEEDED
                    end = strings.index(b"\0", value)
                    names.append(strings[value:end].decode())
        return names


def chain(root, rel, picked):
    """Add rel and, when it is a symlink, everything it points through."""
    seen = 0
    while rel not in picked:
        picked.add(rel)
        full = os.path.join(root, rel)
        parent = os.path.dirname(rel)
        while parent:
            if os.path.islink(os.path.join(root, parent)):
                chain(root, parent, picked)
            parent = os.path.dirname(parent)
        if not os.path.islink(full):
            return rel
        target = os.readlink(full)
        base = "" if target.startswith("/") else os.path.dirname(rel)
        rel = os.path.normpath(os.path.join(base, target.lstrip("/")))
        seen += 1
        if seen > 40:
            die(f"symlink loop at {rel}")
    return rel


def resolve(root, rel):
    # An absolute link starts at the root's top, not at this machine's.
    for _ in range(40):
        full = os.path.join(root, rel)
        if not os.path.islink(full) or not os.readlink(full).startswith("/"):
            break
        rel = os.readlink(full).lstrip("/")
    full = os.path.realpath(os.path.join(root, rel))
    real_root = os.path.realpath(root)
    if not full.startswith(real_root + os.sep):
        die(f"{rel} points outside the root")
    return os.path.relpath(full, real_root)


def find_lib(root, name):
    for d in LIB_DIRS:
        rel = os.path.join(d, name)
        if os.path.lexists(os.path.join(root, rel)):
            return rel
    return None


def copyrights(root, picked):
    """The copyright files of the Debian packages the picked files are from."""
    files = {rel for rel in picked if not os.path.isdir(os.path.join(root, rel))}
    for listing in glob.glob(os.path.join(root, "var/lib/dpkg/info/*.list")):
        with open(listing, encoding="utf-8", errors="replace") as f:
            paths = {line.strip().lstrip("/") for line in f}
        paths |= {"usr/" + p for p in paths if p.startswith(("bin/", "lib/", "sbin/"))}
        if paths & files:
            package = os.path.basename(listing)[:-len(".list")].split(":")[0]
            rel = f"usr/share/doc/{package}/copyright"
            if os.path.exists(os.path.join(root, rel)):
                # The folder may be a link to that of another package.
                yield resolve(root, rel)


def main():
    if len(sys.argv) != 4:
        die("usage: harvest.py ROOT LIST OUT.tar")
    root, listing, out = sys.argv[1:]
    picked = set()
    queue = []
    for line in open(listing, encoding="utf-8"):
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        matches = sorted(glob.glob(os.path.join(root, line)))
        if not matches:
            die(f"nothing in the root matches {line}")
        for full in matches:
            rel = os.path.relpath(full, root)
            if os.path.isdir(full) and not os.path.islink(full):
                for d, dirs, files in os.walk(full):
                    for n in dirs + files:
                        p = os.path.relpath(os.path.join(d, n), root)
                        chain(root, p, picked)
                        if os.path.isfile(os.path.join(root, p)):
                            queue.append(resolve(root, p))
                chain(root, rel, picked)
            else:
                chain(root, rel, picked)
                if os.path.isfile(full):
                    queue.append(resolve(root, rel))
    done = set()
    missing = []
    while queue:
        rel = queue.pop()
        if rel in done:
            continue
        done.add(rel)
        for name in needed(os.path.join(root, rel)):
            lib = find_lib(root, name)
            if lib is None:
                missing.append(f"{name} (for {rel})")
                continue
            chain(root, lib, picked)
            queue.append(resolve(root, lib))
    if missing:
        die("missing libraries:\n  " + "\n  ".join(sorted(set(missing))))
    for rel in list(copyrights(root, picked)):
        chain(root, rel, picked)
    with tarfile.open(out, "w", format=tarfile.GNU_FORMAT) as tar:
        for rel in sorted(picked):
            tar.add(os.path.join(root, rel), arcname=rel, recursive=False)
    size = sum(
        os.path.getsize(os.path.join(root, r))
        for r in picked
        if os.path.isfile(os.path.join(root, r)) and not os.path.islink(os.path.join(root, r))
    )
    print(f"harvest: {len(picked)} entries, {size // (1 << 20)} MiB")


if __name__ == "__main__":
    main()
