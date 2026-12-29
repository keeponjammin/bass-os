#!/bin/sh
# Builds dArkOS's U-Boot, cut down by uboot/ to what starts Linux from the SD
# card: work/uboot/u-boot-nodtb.bin and u-boot.dtb.
set -eu

UBOOT_REPO=https://github.com/christianhaitian/rk356x-uboot.git
UBOOT_COMMIT=034e8a4406e117e958e5dc5d73694a8bb82de47c

if [ "${1:-}" = inside ]; then
	apt-get -qq update >/dev/null
	apt-get -qq install -y --no-install-recommends gcc make bison flex bc libc6-dev python3 \
		device-tree-compiler libssl-dev ca-certificates git >/dev/null
	. /src/build/toolchain.sh
	checkout "$UBOOT_REPO" "$UBOOT_COMMIT" /uboot
	cd /uboot
	SOURCE_DATE_EPOCH=$(git log -1 --format=%ct)
	export SOURCE_DATE_EPOCH
	for p in /src/uboot/patches/*.patch; do git apply "$p"; done
	run() {
		make -j"$(nproc)" HOSTCFLAGS="-O2 -fomit-frame-pointer -fcommon -w" "$@" >> /tmp/log 2>&1 \
			|| { tail -60 /tmp/log; exit 1; }
	}
	run rk3568_defconfig
	cat configs/rk3566.config /src/uboot/fast.config >> .config
	run olddefconfig
	run u-boot-nodtb.bin u-boot.dtb u-boot.bin
	tools/fdtgrep -b u-boot,dm-pre-reloc -b u-boot,dm-spl -RT u-boot.dtb -n /chosen -O dtb -o /out/u-boot.dtb
	cp u-boot-nodtb.bin /out/
	exit
fi

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"
rm -rf "$WORK/uboot"
mkdir -p "$WORK/uboot"
docker run --rm --platform linux/amd64 -v "$ROOT":/src:ro -v "$WORK/uboot":/out \
	debian:trixie-slim sh /src/build/uboot.sh inside
stamp uboot > "$WORK/uboot/stamp"
