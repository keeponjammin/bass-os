#!/bin/sh
# Builds dArkOS's kernel with dArkOS's compiler, plus kernel/trim.config and
# kernel/patches/: work/kernel/Image and modules.tar.
set -eu

KERNEL_REPO=https://github.com/christianhaitian/kernel_5_10_226.git
KERNEL_COMMIT=2120c5ebc92961aaa0df412dc072bcc111a9b769
RELEASE=5.10.226

if [ "${1:-}" = inside ]; then
	apt-get -qq update >/dev/null
	apt-get -qq install -y --no-install-recommends \
		bc bison flex make gcc g++ libc6-dev libssl-dev python3 python-is-python3 cpio kmod ccache \
		git ca-certificates xz-utils file >/dev/null
	. /src/build/toolchain.sh
	mkdir /opt/ccache
	for t in gcc g++ cpp; do ln -s /usr/bin/ccache "/opt/ccache/aarch64-linux-gnu-$t"; done
	export PATH="/opt/ccache:$PATH" CCACHE_DIR=/ccache CCACHE_MAXSIZE=2G CCACHE_COMPILERCHECK=content

	checkout "$KERNEL_REPO" "$KERNEL_COMMIT" /kernel
	cd /kernel
	export ARCH=arm64 KBUILD_BUILD_USER=bassos KBUILD_BUILD_HOST=rgb30 KBUILD_BUILD_VERSION=1
	run() { make -j"$(nproc)" "$@"; }

	run -s rk3566_optimized_linux_defconfig
	cp .config /tmp/darkos.config
	for p in /src/kernel/patches/*.patch; do git apply "$p"; done
	scripts/kconfig/merge_config.sh -m .config /src/kernel/trim.config >/dev/null
	run -s olddefconfig
	python3 /src/kernel/check-config.py /tmp/darkos.config .config /src/kernel/trim.config /src/kernel/check.txt . \
		> /out/config-changes.txt || { cat /out/config-changes.txt; exit 1; }
	[ "$(run -s kernelrelease)" = "$RELEASE" ] || { echo "the kernel release is not $RELEASE" >&2; exit 1; }

	run Image modules > /tmp/log 2>&1 || { tail -100 /tmp/log; exit 1; }
	run -s modules_install INSTALL_MOD_PATH=/tmp/modules
	rm -f "/tmp/modules/lib/modules/$RELEASE/build" "/tmp/modules/lib/modules/$RELEASE/source"
	tar -C /tmp/modules/lib/modules --owner=0 --group=0 -cf /out/modules.tar "$RELEASE"
	cp arch/arm64/boot/Image System.map /out/
	cp .config /out/config
	chmod -R a+rX /out /ccache
	exit
fi

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"
rm -rf "$WORK/kernel"
mkdir -p "$WORK/kernel" "$WORK/ccache"
docker run --rm --platform linux/amd64 -v "$ROOT":/src:ro -v "$WORK/kernel":/out -v "$WORK/ccache":/ccache \
	debian:trixie-slim sh /src/build/kernel.sh inside
stamp kernel > "$WORK/kernel/stamp"
