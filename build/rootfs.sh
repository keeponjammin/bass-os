#!/bin/sh
# Puts the root filesystem together: work/rootfs.tar.
set -eu

if [ "${1:-}" = inside ]; then
	fail() { echo "FATAL: $*" >&2; exit 1; }
	R=/tmp/rootfs
	SHARE=$R/usr/share/bassos
	P=/src/work/programs
	apk add -q python3
	mkdir -p "$R"
	cd "$R"
	mkdir -p usr/bin usr/sbin usr/lib/modules usr/libexec usr/share proc sys dev run var data mnt/sdcard mnt/system media
	for d in bin sbin lib; do ln -s "usr/$d" "$d"; done
	install -d -m 700 root
	install -d -m 1777 tmp

	install -m 755 "$P/busybox" usr/bin/busybox
	chroot "$R" /usr/bin/busybox --install -s
	rm -f usr/sbin/fbsplash usr/bin/fbsplash
	tar -xf /src/work/harvest/root.tar
	ln -sf libEGL.so.1 usr/lib/libEGL.so
	ln -sf libGLESv2.so.2 usr/lib/libGLESv2.so

	# The Wi-Fi driver of our own kernel. Its vermagic decides whether it loads.
	mkdir /tmp/modules
	tar -xf /src/work/kernel/modules.tar -C /tmp/modules
	wifi=kernel/drivers/net/wireless/rockchip_wlan/rtl8821cs
	mkdir -p "usr/lib/modules/5.10.226/${wifi%/*}"
	cp -a "/tmp/modules/5.10.226/$wifi" "usr/lib/modules/5.10.226/$wifi"
	cp -a /tmp/modules/5.10.226/modules.* usr/lib/modules/5.10.226/
	ln -s "5.10.226/$wifi/8821cs.ko" usr/lib/modules/8821cs.ko
	magic=$(LC_ALL=C grep -a -o -E '[0-9]+\.[0-9]+\.[0-9]+[^ ]* SMP[ a-z_]* aarch64' /src/work/kernel/Image | sort -u)
	LC_ALL=C grep -a -q "vermagic=$magic" usr/lib/modules/8821cs.ko || fail "8821cs.ko is not of this kernel ($magic)"

	cp -R /src/overlay/. .
	find etc/init.d usr/bin/timedatectl usr/sbin/bassos-* usr/sbin/expand-storage usr/sbin/frontend-session \
		usr/sbin/rgb30-dtb-check usr/sbin/serial-getty usr/sbin/usb-gadget-adb usr/share/udhcpc \
		-type f -exec chmod 755 {} +
	ln -s usr/bin/busybox init
	cat > etc/bassos-release <<-RELEASE
		BASSOS=1
		BASSOS_PLATFORM=rk3566
		BASSOS_VERSION=$VERSION
		BASSOS_BUILD=$BUILD
		BASSOS_TARGET=rgb30
		BASSOS_DEVICE=rgb30
		BASSOS_MODEL="RGB30"
		BASSOS_MODEL_STRING=RGB30
		BASSOS_PANEL_ROTATION_CCW=0
		BASSOS_WIFI=1
		BASSOS_BLUETOOTH=0
		BASSOS_DISK=/dev/mmcblk1
		BASSOS_CARD=/dev/mmcblk1p6
		BASSOS_REPOSITORY=$REPOSITORY
	RELEASE
	cat > etc/os-release <<-RELEASE
		NAME="Bass OS"
		ID=bassos
		VERSION_ID=$VERSION
		PRETTY_NAME="Bass OS $VERSION (RGB30)"
	RELEASE

	# The root is read-only: what changes is made in /run at every start.
	mv etc/shadow "$SHARE/shadow"
	chmod 600 "$SHARE/shadow"
	for f in shadow resolv.conf machine-id localtime hosts hostname; do ln -sf "/run/$f" "etc/$f"; done
	ln -sf /proc/self/mounts etc/mtab

	for f in bassos-splash bassos-preload bassos-boottime bassos-mounts bassos-charge bassos-menu curl; do
		install -m 755 "$P/$f" "usr/bin/$f"
	done
	for f in gptgrow e2fsck adbd avahi-daemon dropbearmulti; do install -m 755 "$P/$f" "usr/sbin/$f"; done
	for f in dropbear dropbearkey dbclient scp; do ln -sf dropbearmulti "usr/sbin/$f"; done
	ln -sf ../sbin/dropbearmulti usr/bin/scp
	install -m 755 "$P/sftp-server" usr/libexec/sftp-server
	install -D -m 644 "$P/ca-certificates.crt" etc/ssl/certs/ca-certificates.crt
	cp /src/assets/splash.bin /src/assets/card-readme.txt /src/assets/bassos.conf "$SHARE/"
	mkdir -p usr/share/licenses
	cp /src/assets/licenses/* "$P"/licenses/* usr/share/licenses/
	chroot "$R" /usr/sbin/ldconfig

	# After ldconfig, which reads libraries by their layout in the file.
	mali=$(head -n1 /src/assets/driver-pages.list | cut -f1)
	front=$(python3 -I /src/tools/frontload.py "$R$mali" /src/assets/driver-pages.list "${mali##*/}" /tmp/mali 0)
	cat /tmp/mali > "$R$mali"
	printf '%s\t%s\t0\t%s\n' "$mali" "$(stat -c %s "$R$mali")" "$front" >> "$SHARE/preload.list"

	# Every program and library has to find its libraries in this root.
	has_loader='import struct, sys
d = open(sys.argv[1], "rb").read(4096)
at, (size, n) = struct.unpack_from("<Q", d, 32)[0], struct.unpack_from("<HH", d, 54)
sys.exit(3 not in [struct.unpack_from("<I", d, at + i * size)[0] for i in range(n)])'
	{
		find usr/bin usr/sbin usr/libexec -type f
		find usr/lib/aarch64-linux-gnu -maxdepth 1 -type f -name '*.so*'
	} | while read -r f; do
		[ "$(head -c4 "$f" | tail -c3)" = ELF ] || continue
		out=$(chroot "$R" /usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1 --list "/$f" 2>&1) || {
			case "$out" in *"not a dynamic executable"* | *"statically linked"*) continue ;; esac
			# The loader may crash on a static program, and only on that.
			case "$f" in *.so*) ;; *) python3 -I -c "$has_loader" "$f" || continue ;; esac
			echo "$f: the loader fails on it"
		}
		echo "$out" | grep 'not found' | sed "s|^|$f: |" || true
	done > /tmp/missing 2>/dev/null
	[ ! -s /tmp/missing ] || { cat /tmp/missing; fail "libraries are missing"; }

	mknod -m 600 dev/console c 5 1
	mknod -m 666 dev/null c 1 3
	chown -R 0:0 "$R"
	tar -cf /out/rootfs.tar -C "$R" .
	echo "rootfs: $(du -sh "$R" | cut -f1)"
	exit
fi

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"
need harvest programs kernel
docker run --rm --platform linux/arm64 -v "$ROOT":/src:ro -v "$WORK":/out \
	-e VERSION="$VERSION" -e BUILD="$BUILD" -e REPOSITORY="${BASSOS_REPOSITORY:-keeponjammin/bass-os}" \
	alpine:3.20 sh /src/build/rootfs.sh inside
