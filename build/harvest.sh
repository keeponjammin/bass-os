#!/bin/sh
# Takes what harvest.list names, and every library that needs, out of dArkOS's
# root: work/harvest/root.tar, and the device trees of both board revisions.
set -eu

if [ "${1:-}" = inside ]; then
	mkdir /tmp/root
	tar -xf /work/darkos/rootfs.tar -C /tmp/root
	python3 -I /src/build/harvest.py /tmp/root /src/build/harvest.list /work/harvest/root.tar
	for v in v1 v2; do
		cp "/tmp/root/usr/local/bin/rgb30dtbs/rk3566-rgb30.dtb.$v" "/work/harvest/rk3566-rgb30-$v.dtb"
	done
	exit
fi

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"
[ -f "$WORK/darkos/rootfs.tar" ] || { echo "no work/darkos/rootfs.tar: sh build/unpack.sh" >&2; exit 1; }
rm -rf "$WORK/harvest"
mkdir -p "$WORK/harvest"
docker run --rm --platform "$HOST_PLATFORM" -v "$ROOT":/src:ro -v "$WORK":/work \
	python:3.13-alpine sh /src/build/harvest.sh inside
stamp harvest > "$WORK/harvest/stamp"
