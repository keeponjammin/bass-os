#!/bin/sh
# Builds the image and the system update into work/. A part whose sources have
# not changed since the last time is not built again.
set -eu
ROOT=$(cd -- "$(dirname -- "$0")" && pwd)
. "$ROOT/build/common.sh"

if ! current harvest; then
	sh "$ROOT/build/fetch.sh"
	sh "$ROOT/build/unpack.sh"
fi
for part in harvest programs kernel uboot; do
	current "$part" || sh "$ROOT/build/$part.sh"
done
sh "$ROOT/build/rootfs.sh"
sh "$ROOT/build/image.sh"
