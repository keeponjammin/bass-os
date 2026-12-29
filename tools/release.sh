#!/bin/sh
# Adds to work/release/ what a release needs beside the image and the update:
# the example, smaller updates from the versions given, checksums, and
# bassos.json, which bassos-update reads.
#   sh tools/release.sh [OLDER.bassupd...]
set -eu
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"
NAME=bassos-rgb30-$VERSION
OUT=$WORK/release
[ -f "$OUT/$NAME.bassupd" ] || { echo "no $NAME.bassupd: sh build.sh" >&2; exit 1; }

sh "$ROOT/examples/hello/build.sh"
rm -f "$OUT/Hello.zip" "$OUT/$NAME"-from-*
mkdir -p "$WORK/older"
rm -f "$WORK/older"/*
for old; do cp "$old" "$WORK/older/"; done
docker run --rm -i --platform "$HOST_PLATFORM" -v "$ROOT":/src:ro -v "$WORK/older":/older:ro -v "$OUT":/out \
	-e NAME="$NAME" -e VERSION="$VERSION" python:3.13-alpine sh -eu <<'INSIDE'
cd /out
for old in /older/*.bassupd; do
	[ -f "$old" ] || continue
	from=${old##*/bassos-rgb30-}
	python3 -I /src/tools/mkdelta.py --from "$old" --to "$NAME.bassupd" --out "$NAME-from-${from%.bassupd}.bassupd"
done
rm -f ./*.sha256
python3 -I - <<'PYTHON'
import glob, hashlib, json, os, shutil

name, version = os.environ["NAME"], os.environ["VERSION"]


def entry(path):
    with open(path, "rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    return {"name": path, "sha256": digest, "size": os.path.getsize(path)}


shutil.make_archive("Hello", "zip", "/src/examples/hello/out", "Hello")
update = entry(f"{name}.bassupd")
start = f"{name}-from-"
update["deltas"] = [entry(path) | {"from": path[len(start):-len(".bassupd")]}
                    for path in sorted(glob.glob(f"{start}*.bassupd"))]
with open("bassos.json", "w") as f:
    json.dump({"bassos": {"version": version, "tag": f"v{version}", "files": {"rgb30": update}}}, f, indent=2)
    f.write("\n")
with open("SHA256SUMS", "w") as f:
    for path in sorted(p for p in os.listdir(".") if p != "SHA256SUMS"):
        f.write(f"{entry(path)['sha256']}  {path}\n")
PYTHON
cat SHA256SUMS
INSIDE
