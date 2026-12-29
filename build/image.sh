#!/bin/sh
# Makes the image for a card and the system update from the parts in work/:
# work/release/bassos-rgb30-<version>.img.xz and .bassupd.
set -eu

if [ "${1:-}" = inside ]; then
	fail() { echo "FATAL: $*" >&2; exit 1; }
	apk add -q e2fsprogs e2fsprogs-extra dosfstools mtools python3 sgdisk xz dtc lz4 u-boot-tools
	export MTOOLS_SKIP_CHECK=1
	W=/src/work
	NAME="bassos-rgb30-$VERSION"
	OUT="/tmp/$NAME.img"
	STOCK=$W/darkos/boot-prefix.img
	MIB=2048
	TOTAL=$(((16 + 128 + 2 * 512 + 128 + 64 + 1) * MIB))
	sectors() { dd if="$1" bs=512 skip="$2" count="$3" status=none; }

	# The first 16 MiB are dArkOS's, with our U-Boot as the first of the two
	# copies in the loader. The SPL starts the second when the first is damaged.
	cp "$STOCK" "$OUT"
	truncate -s $((TOTAL * 512)) "$OUT"
	sectors "$STOCK" 16384 4096 > /tmp/loader.stock
	python3 -I /src/tools/mkloader.py /tmp/loader.stock $W/uboot/u-boot-nodtb.bin $W/uboot/u-boot.dtb /tmp/loader
	dd if=/tmp/loader of="$OUT" bs=512 seek=16384 conv=notrunc status=none
	# With a logo in the resource partition U-Boot would start the display, wrongly,
	# and the panel would stay dark.
	! sectors "$STOCK" 24576 8192 | LC_ALL=C grep -a -q ENTRlogo || fail "dArkOS has a boot logo now"
	eval "$(python3 -I /src/build/mkgpt.py "$OUT" "$TOTAL")"

	lz4 -12 -B7 -BI -c -q $W/kernel/Image > /tmp/Image.lz4
	python3 -I /src/tools/mkuimage.py --image $W/kernel/Image --lz4 /tmp/Image.lz4 --out /tmp/Image
	for v in v1 v2; do
		cp "$W/harvest/rk3566-rgb30-$v.dtb" /tmp/
		sh /src/build/devicetree.sh "/tmp/rk3566-rgb30-$v.dtb"
	done
	(. /src/overlay/usr/share/bassos/slots.sh && extlinux_conf a Image) > /tmp/extlinux.conf
	mkfs.vfat -F 32 -n BOOTFS -S 512 --offset "$BOOT_START" "$OUT" $((BOOT_SECTORS / 2)) >/dev/null
	BOOT="$OUT@@$((BOOT_START * 512))"
	mmd -i "$BOOT" ::/extlinux ::/a
	mcopy -i "$BOOT" /tmp/Image /tmp/rk3566-rgb30-v1.dtb /tmp/rk3566-rgb30-v2.dtb ::/a/
	mcopy -i "$BOOT" /tmp/rk3566-rgb30-v1.dtb ::/a/rk3566-rgb30.dtb
	mcopy -i "$BOOT" /tmp/extlinux.conf ::/extlinux/

	mkdir /tmp/root
	tar -xf $W/rootfs.tar -C /tmp/root
	grep -qx "BASSOS_BUILD=$BUILD" /tmp/root/etc/bassos-release || fail "work/rootfs.tar is not of $BUILD: sh build/rootfs.sh"
	# orphan_file is newer than kernel 5.10.
	mke2fs -q -F -t ext4 -O ^orphan_file -b 4096 -L rootfs -d /tmp/root \
		-E offset=$((ROOT_START * 512)) "$OUT" $((ROOT_SECTORS / 8))
	mke2fs -q -F -t ext4 -O ^orphan_file -b 4096 -L userdata \
		-E offset=$((DATA_START * 512)) "$OUT" $((DATA_SECTORS / 8))
	mkfs.vfat -F 32 -n BASSOS -S 512 --offset "$PRIMARY_START" "$OUT" $((PRIMARY_SECTORS / 2)) >/dev/null

	sgdisk -v "$OUT" | grep -q "No problems found" || fail "the partition table"
	sgdisk -p "$OUT" | tail -8
	for part in "64 16320" "20480 12288"; do
		set -- $part
		sectors "$STOCK" "$1" "$2" > /tmp/want
		sectors "$OUT" "$1" "$2" | cmp -s - /tmp/want || fail "dArkOS's loader changed"
	done
	sectors "$OUT" 16384 4096 | cmp -s - /tmp/loader || fail "U-Boot is not in the image"
	mcopy -n -i "$BOOT" ::/a/Image /tmp/Image.back
	tail -c +65 /tmp/Image.back | lz4 -dc -q | cmp -s - $W/kernel/Image || fail "the kernel does not unpack"
	for part in "root $ROOT_START $ROOT_SECTORS" "data $DATA_START $DATA_SECTORS"; do
		set -- $part
		dd if="$OUT" of="/tmp/$1.img" bs=1M iflag=skip_bytes,count_bytes skip=$(($2 * 512)) count=$(($3 * 512)) status=none
		e2fsck -fn "/tmp/$1.img" >/dev/null 2>&1 || fail "the $1 filesystem"
	done

	python3 -I /src/tools/mkupdate.py --rootfs /tmp/root.img --kernel /tmp/Image \
		--dtb-v1 /tmp/rk3566-rgb30-v1.dtb --dtb-v2 /tmp/rk3566-rgb30-v2.dtb \
		--version "$VERSION" --build "$BUILD" --out "/out/$NAME.bassupd"
	xz -T0 -6 -c "$OUT" > "/out/$NAME.img.xz"
	ls -l /out
	exit
fi

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"
need harvest programs kernel uboot
[ -f "$WORK/rootfs.tar" ] || { echo "no work/rootfs.tar: sh build/rootfs.sh" >&2; exit 1; }
rm -rf "$WORK/release"
mkdir -p "$WORK/release"
docker run --rm --platform "$HOST_PLATFORM" -v "$ROOT":/src:ro -v "$WORK/release":/out \
	-e VERSION="$VERSION" -e BUILD="$BUILD" alpine:3.20 sh /src/build/image.sh inside
