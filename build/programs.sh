#!/bin/sh
# Builds the static programs of the root into work/programs/, each in its own
# arm64 container.
set -eu

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"
OUT="$WORK/programs"
rm -rf "$OUT"
mkdir -p "$OUT/licenses"

# in_alpine RECIPE [docker options]
in_alpine() {
	recipe=$1
	shift
	docker run --rm --platform linux/arm64 -v "$OUT":/out "$@" alpine:3.20 sh -euc "$recipe"
}

# BusyBox as Alpine packages it, and dropbear's programs as one binary.
build_busybox_dropbear() {
	in_alpine '
		apk add -q busybox-static build-base zlib-dev zlib-static curl
		install -m 755 /bin/busybox.static /out/busybox

		DB=dropbear-2024.85
		cd /tmp
		SUM=86b036c433a69d89ce51ebae335d65c47738ccf90d13e5eb0fea832e556da502
		curl -fsSL -o "$DB.tar.bz2" "https://matt.ucc.asn.au/dropbear/releases/$DB.tar.bz2"
		printf "%s  %s\n" "$SUM" "$DB.tar.bz2" | sha256sum -c -
		tar -xf "$DB.tar.bz2"
		cd "$DB"
		./configure --disable-lastlog --disable-wtmp --enable-static > /dev/null
		make -j"$(nproc)" MULTI=1 PROGRAMS="dropbear dropbearkey dbclient scp" > /dev/null
		install -m 755 dropbearmulti /out/dropbearmulti
		cp LICENSE /out/licenses/dropbear.txt
	'
}

# curl with OpenSSL and zlib only, and Alpine's CA certificates.
build_curl() {
	in_alpine '
		apk add -q build-base ca-certificates openssl-dev openssl-libs-static \
			perl tar xz zlib-dev zlib-static
		V=8.21.0
		SUM=aa1b66a70eace83dc624508745646c08ae561de512ab403adffb93ac87fc72e6
		cd /tmp
		wget -q "https://curl.se/download/curl-$V.tar.xz"
		printf "%s  %s\n" "$SUM" "curl-$V.tar.xz" | sha256sum -c -
		tar -xf "curl-$V.tar.xz"
		cd "curl-$V"
		./configure --enable-static --disable-shared --with-openssl --with-zlib \
			--without-brotli --without-libidn2 --without-libpsl --without-nghttp2 \
			--without-zstd --disable-manual --disable-ldap --disable-ldaps \
			--disable-dict --disable-gopher --disable-imap --disable-mqtt \
			--disable-pop3 --disable-rtsp --disable-smb --disable-smtp \
			--disable-telnet --disable-tftp > /dev/null
		make LDFLAGS=-all-static -j"$(nproc)" > /dev/null
		strip -o /out/curl src/curl
		chmod 755 /out/curl
		cp /etc/ssl/certs/ca-certificates.crt /out/
		cp COPYING /out/licenses/curl.txt
	'
}

# The programs in src/.
build_own() {
	in_alpine '
		apk add -q linux-headers build-base
		for pair in splash:bassos-splash gptgrow:gptgrow preload:bassos-preload \
			boottime:bassos-boottime mounts:bassos-mounts charge:bassos-charge menu:bassos-menu; do
			src=${pair%%:*} bin=${pair#*:}
			gcc -static -O2 -Wall -Wextra -Werror -o "/out/$bin" "/src/$src.c"
			strip "/out/$bin"
		done
	' -v "$ROOT/src":/src:ro
}

build_e2fsck() {
	in_alpine '
		apk add -q build-base ca-certificates linux-headers tar xz
		V=1.47.2
		SUM=08242e64ca0e8194d9c1caad49762b19209a06318199b63ce74ae4ef2d74e63c
		cd /tmp
		wget -q "https://mirrors.edge.kernel.org/pub/linux/kernel/people/tytso/e2fsprogs/v$V/e2fsprogs-$V.tar.xz"
		printf "%s  %s\n" "$SUM" "e2fsprogs-$V.tar.xz" | sha256sum -c -
		tar -xf "e2fsprogs-$V.tar.xz"
		cd "e2fsprogs-$V"
		./configure LDFLAGS=-static --disable-nls --disable-fsck --disable-debugfs \
			--disable-imager --disable-resizer --disable-defrag --disable-uuidd \
			--disable-fuse2fs --disable-e2initrd-helper --disable-mmp --disable-tdb > /dev/null
		make libs -j"$(nproc)" > /dev/null 2>&1
		make e2fsck -C e2fsck -j"$(nproc)" > /dev/null 2>&1
		strip -o /out/e2fsck e2fsck/e2fsck
		chmod 755 /out/e2fsck
		cp NOTICE /out/licenses/e2fsprogs.txt
	'
}

# OpenSSH's sftp-server, which dropbear starts for each sftp session.
build_sftp_server() {
	in_alpine '
		apk add -q build-base ca-certificates linux-headers zlib-dev zlib-static
		V=10.4p1
		SUM=ef6026dd2aea8d56059638d5d3262902c892ceba9f88395835e0d06d3fb63238
		cd /tmp
		wget -q "https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-$V.tar.gz"
		printf "%s  %s\n" "$SUM" "openssh-$V.tar.gz" | sha256sum -c -
		tar -xf "openssh-$V.tar.gz"
		cd "openssh-$V"
		./configure LDFLAGS=-static --without-openssl --without-pam --without-zlib > /dev/null
		make sftp-server > /dev/null
		strip -o /out/sftp-server sftp-server
		chmod 755 /out/sftp-server
		cp LICENCE /out/licenses/openssh.txt
	'
}

# adbd the way Buildroot builds it: Debian's patches, then src/adbd-patches.
build_adbd() {
	in_alpine '
		apk add -q build-base bsd-compat-headers ca-certificates linux-headers \
			openssl-dev openssl-libs-static patch pkgconf tar xz zlib-dev zlib-static
		V=4.2.2+git20130218
		ORIG=android-tools_$V.orig.tar.xz
		DEB=android-tools_$V-3ubuntu41.debian.tar.gz
		LP=https://launchpad.net/ubuntu/+archive/primary/+files
		# Launchpad is down now and then; the Internet Archive has the same files.
		ARCHIVE=https://web.archive.org/web/2id_/https://launchpadlibrarian.net
		get() {
			for url in "$LP/$1" "$LP/$1" "$ARCHIVE/$2/$1" "$ARCHIVE/$2/$1"; do
				wget -q -T 60 -O "$1" "$url" && return 0
				sleep 10
			done
			echo "could not fetch $1" >&2
			return 1
		}
		cd /tmp
		get "$ORIG" 131566234
		get "$DEB" 199160784
		printf "%s  %s\n" 9bfba987e1351b12aa983787b9ae4424ab752e9e646d8e93771538dc1e5d932f "$ORIG" | sha256sum -c -
		printf "%s  %s\n" 73c3078de3e44d8a3cadf7a360863c63155d9d558c2f0933cf38ad901a3f5998 "$DEB" | sha256sum -c -
		tar -xf "$ORIG"
		cd /tmp/android-tools
		tar -xf "/tmp/$DEB"
		grep -v "^[[:space:]]*$" debian/patches/series | while read -r name; do
			patch -g0 -p1 -E -i "debian/patches/$name" > /dev/null
		done
		for name in /patches/0*.patch; do
			patch -g0 -p1 -E -i "$name" > /dev/null
		done
		mkdir -p out
		make -C out -f "$PWD/debian/makefiles/adbd.mk" SRCDIR="$PWD" \
			CC=gcc LIBS="-lc -lpthread -lz -lcrypto" LDFLAGS=-static > /dev/null 2>&1
		strip out/adbd
		install -m 755 out/adbd /out/adbd
		cp debian/copyright /out/licenses/adbd.txt
	' -v "$ROOT/src/adbd-patches":/patches:ro
}

# avahi-daemon for <hostname>.local, without D-Bus.
build_avahi() {
	in_alpine '
		apk add -q build-base pkgconf linux-headers \
			expat-dev expat-static libevent-dev libevent-static
		cd /tmp
		LD=libdaemon-0.14
		wget -q "https://0pointer.de/lennart/projects/libdaemon/$LD.tar.gz"
		printf "%s  %s\n" fd23eb5f6f986dcc7e708307355ba3289abe03cc381fc47a80bca4a50aa6b834 "$LD.tar.gz" | sha256sum -c -
		tar -xf "$LD.tar.gz"
		# Its config.guess predates aarch64 kernels, hence --build.
		(cd "$LD" \
			&& ./configure --build=aarch64-unknown-linux-gnu \
				--prefix=/usr --disable-shared --enable-static > /dev/null \
			&& make -C libdaemon -j"$(nproc)" > /dev/null \
			&& make -C libdaemon install > /dev/null)

		AV=avahi-0.8
		wget -q "https://github.com/lathiat/avahi/releases/download/v0.8/$AV.tar.gz"
		printf "%s  %s\n" 060309d7a333d38d951bc27598c677af1796934dbd98e1024e7ad8de798fedda "$AV.tar.gz" | sha256sum -c -
		tar -xf "$AV.tar.gz"
		cd "$AV"
		./configure --build=aarch64-unknown-linux-gnu --with-distro=none \
			--prefix=/usr --localstatedir=/var --sysconfdir=/etc \
			--enable-static --disable-shared \
			--disable-dbus --disable-gdbm --disable-glib --disable-gobject \
			--disable-gtk3 --disable-qt4 --disable-qt5 \
			--disable-pygobject --disable-python --disable-python-dbus \
			--disable-doxygen-doc --disable-manpages --disable-xmltoman \
			--disable-compat-libdns_sd --disable-compat-howl \
			LIBDAEMON_CFLAGS=-I/usr/include LIBDAEMON_LIBS=-ldaemon > /dev/null
		make -j"$(nproc)" all > /dev/null
		# libtool drops a plain -static when it links programs.
		cd avahi-daemon
		touch main.c
		make avahi-daemon LDFLAGS=-all-static > /dev/null
		strip -o /out/avahi-daemon avahi-daemon
		chmod 755 /out/avahi-daemon
		cp ../LICENSE /out/licenses/avahi.txt
		cp "/tmp/$LD/LICENSE" /out/licenses/libdaemon.txt
	'
}

for part in busybox_dropbear curl own e2fsck sftp_server adbd avahi; do
	{ "build_$part" > "$OUT/$part.log" 2>&1 && rm "$OUT/$part.log"; } &
done
wait
for log in "$OUT"/*.log; do
	[ -f "$log" ] || continue
	tail -n 40 "$log" >&2
	echo "failed: $(basename "$log" .log)" >&2
	exit 1
done
stamp programs > "$OUT/stamp"
