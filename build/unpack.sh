#!/bin/sh
# Takes the dArkOS image apart into work/darkos/:
#   boot-prefix.img   the first 16 MiB: loader, U-Boot and resource partition
#   rootfs.tar        the root filesystem
set -eu

if [ "${1:-}" = image ]; then
	apt-get -qq update >/dev/null
	apt-get -qq install -y --no-install-recommends 7zip gdisk >/dev/null
	cd /tmp
	7z x -y -bd -o/tmp /download/dArkOS_RGB30_*.img.7z.001 >/dev/null
	img=$(ls /tmp/dArkOS_RGB30_*.img)
	dd if="$img" of=/out/boot-prefix.img bs=512 count=32768 status=none
	first=$(sgdisk -i 4 "$img" | sed -n 's/^First sector: \([0-9]*\).*/\1/p')
	last=$(sgdisk -i 4 "$img" | sed -n 's/^Last sector: \([0-9]*\).*/\1/p')
	dd if="$img" of=/out/root.btrfs bs=1M iflag=skip_bytes,count_bytes \
		skip=$((first * 512)) count=$(((last - first + 1) * 512)) status=none
	exit
fi

if [ "${1:-}" = root ]; then
	apk add -q btrfs-progs tar
	mkdir /tmp/root
	btrfs restore -S -m -x -i /out/root.btrfs /tmp/root > /tmp/log 2>&1 || true
	! grep ERROR /tmp/log || exit 1
	tar -C /tmp/root -cf /out/rootfs.tar .
	rm /out/root.btrfs
	exit
fi

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"
mkdir -p "$WORK/darkos"
docker run --rm --platform "$HOST_PLATFORM" -v "$ROOT/build":/build:ro \
	-v "$WORK/download":/download:ro -v "$WORK/darkos":/out debian:trixie-slim sh /build/unpack.sh image
# btrfs-progs before 7 restores small zstd files as empty ones, hence edge.
docker run --rm -v "$ROOT/build":/build:ro -v "$WORK/darkos":/out alpine:edge sh /build/unpack.sh root
