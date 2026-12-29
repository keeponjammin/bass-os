#!/usr/bin/env python3
"""Put the pages of a library that a start needs at the front of the file, so
that they are read in one go.

    frontload.py LIBRARY LIST NAME OUT [GAP]

LIST is what `bassos-preload -r` recorded, NAME the library's name in it. The
library stays the same in memory: every PT_LOAD is split into pieces that point
at where their pages went. Prints how many pages are at the front.
"""
import struct
import sys

PAGE = 4096
PT_LOAD = 1
HEADER = "<IIQQQQQQ"


def die(message):
    sys.exit(f"frontload: {message}")


def program_headers(data):
    start, = struct.unpack_from("<Q", data, 32)
    count, = struct.unpack_from("<H", data, 56)
    return [struct.unpack_from(HEADER, data, start + 56 * i) for i in range(count)]


def memory(data):
    """Every page as the loader maps it: number -> (flags, bytes)."""
    pages = {}
    for kind, flags, offset, address, _, in_file, in_memory, _ in program_headers(data):
        if kind != PT_LOAD:
            continue
        first, end = address // PAGE, offset + in_file
        for number in range(first, (address + in_memory + PAGE - 1) // PAGE):
            at = offset - address % PAGE + (number - first) * PAGE
            stop = at + PAGE
            if in_memory > in_file:
                stop = max(at, min(end, stop))
            content = data[at:stop] if at < end else b""
            if number in pages:
                die(f"page {number * PAGE:#x} is mapped twice")
            pages[number] = flags, bytes(content).ljust(PAGE, b"\0")
    return pages


def wanted(listing, name, size):
    pages = {0}
    with open(listing, encoding="utf-8") as lines:
        for line in lines:
            path, length, first, count = line.rstrip("\n").split("\t")
            if path.endswith("/" + name):
                if int(length) != size:
                    die(f"{listing} is for another version of {name}")
                pages.update(range(int(first), int(first) + int(count)))
    return pages


def runs(flags):
    """(value, start, end) for every run of equal values."""
    start = 0
    while start < len(flags):
        end = start
        while end < len(flags) and flags[end] == flags[start]:
            end += 1
        yield flags[start], start, end
        start = end


def split(headers, hot, gap):
    """The PT_LOADs in pieces of only hot or only cold pages."""
    pieces = []
    for kind, flags, offset, address, _, in_file, in_memory, _ in headers:
        if kind != PT_LOAD:
            continue
        if (offset - address) % PAGE or not in_file:
            die("a segment this cannot split")
        first = offset // PAGE
        want = [page in hot for page in range(first, (offset + in_file + PAGE - 1) // PAGE)]
        for value, start, end in list(runs(want)):
            if not value and start and end < len(want) and end - start <= gap:
                want[start:end] = [True] * (end - start)
        for value, start, end in runs(want):
            low = max((first + start) * PAGE, offset)
            high = min((first + end) * PAGE, offset + in_file)
            pieces.append({
                "hot": value, "start": (first + start) * PAGE, "end": (first + end) * PAGE,
                "flags": flags, "low": low, "address": address + low - offset, "in_file": high - low,
                "in_memory": high - low + (in_memory - in_file if end == len(want) else 0),
            })
    return pieces


def main():
    if len(sys.argv) not in (5, 6):
        sys.exit(__doc__)
    source, listing, name, target = sys.argv[1:5]
    gap = int(sys.argv[5]) if len(sys.argv) == 6 else 2
    with open(source, "rb") as f:
        data = f.read()
    headers = program_headers(data)
    pieces = split(headers, wanted(listing, name, len(data)), gap)
    others = [h for h in headers if h[0] != PT_LOAD]
    count = len(pieces) + len(others)

    out = bytearray()
    for hot in (True, False):
        for piece in pieces:
            if piece["hot"] == hot:
                # Where the first byte of the piece went.
                piece["at"] = len(out) + piece["low"] - piece["start"]
                out += data[piece["start"]:piece["end"]].ljust(piece["end"] - piece["start"], b"\0")
        if hot:
            table = len(out)
            out += bytes((count * 56 + PAGE - 1) // PAGE * PAGE)
            front = len(out) // PAGE

    def moved(address):
        for piece in pieces:
            if piece["address"] <= address < piece["address"] + piece["in_file"]:
                return piece["at"] + address - piece["address"]
        return 0

    new = [(PT_LOAD, p["flags"], p["at"], p["address"], p["address"], p["in_file"], p["in_memory"], PAGE)
           for p in pieces]
    new += [(kind, flags, moved(address) if in_file else 0, address, physical, in_file, in_memory, align)
            for kind, flags, _, address, physical, in_file, in_memory, align in others]
    for i, header in enumerate(new):
        struct.pack_into(HEADER, out, table + 56 * i, *header)
    struct.pack_into("<QQ", out, 32, table, 0)
    struct.pack_into("<HHHHH", out, 54, 56, count, 0, 0, 0)

    before, after = memory(data), memory(bytes(out))
    if before.keys() != after.keys():
        die("other pages are mapped")
    for number in before:
        if number and before[number] != after[number]:
            die(f"page {number * PAGE:#x} differs")
    # In the first page only the ELF header may have changed.
    if before[0][1][:32] != after[0][1][:32] or before[0][1][64:] != after[0][1][64:]:
        die("the first page differs")

    with open(target, "wb") as f:
        f.write(out)
    print(front)


if __name__ == "__main__":
    main()
