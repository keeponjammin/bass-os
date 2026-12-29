#!/bin/sh
# Boots work/rootfs.tar in QEMU, with Alpine's kernel and the root as initramfs,
# as far as a stand-in frontend. A second machine has two frontends, of which
# the one in a folder was chosen last. The drivers of the RGB30 are not tested.
set -eu

if [ "${1:-}" != inside ]; then
	ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
	. "$ROOT/build/common.sh"
	[ -f "$WORK/rootfs.tar" ] || { echo "no work/rootfs.tar: sh build/rootfs.sh" >&2; exit 1; }
	exec docker run --rm --platform "$HOST_PLATFORM" -v "$ROOT":/src:ro alpine:3.20 sh /src/tests/test-boot.sh inside
fi

apk add -q qemu-system-aarch64
branch=$(. /etc/os-release && echo "${VERSION_ID%.*}")
repo=https://dl-cdn.alpinelinux.org/alpine/v$branch/main/aarch64
mkdir -p /tmp/guest /tmp/rootfs
cd /tmp/guest
wget -q "$repo/APKINDEX.tar.gz"
tar -xzf APKINDEX.tar.gz
kernel=$(awk -F: '$1 == "P" { p = $2 } $1 == "V" && p == "linux-virt" { print "linux-virt-" $2 ".apk"; exit }' APKINDEX)
wget -q "$repo/$kernel"
tar -xzf "$kernel" boot/vmlinuz-virt 2>/dev/null

rootfs=/tmp/rootfs
tar -xf /src/work/rootfs.tar -C "$rootfs"
cat > "$rootfs/test-card" <<'CARD'
#!/bin/sh
mount -t tmpfs -o size=8m tmpfs /mnt/sdcard
mkdir -p /mnt/sdcard/System
: > /dev/mali0
if grep -q bassos.test=two /proc/cmdline; then
	mkdir -p "/mnt/sdcard/Frontends/A Folder/System"
	: > /mnt/sdcard/System/launch_frontend.sh
	echo "name=Second" > "/mnt/sdcard/Frontends/A Folder/System/frontend.conf"
	printf 'A Folder\n2\n' > /data/frontend
	cat > "/mnt/sdcard/Frontends/A Folder/System/launch_frontend.sh" <<'LAUNCH'
{
	echo "TEST: started $BASSOS_FRONTEND in $PWD, key $(bassos-frontend current)"
	echo "TEST: its card: $(ls "$BASSOS_FRONTEND_ROOT"), the whole: $(ls "$BASSOS_CARD_ROOT" | tr '\n' ' ')"
	echo "TEST: ends $(sed -n 2p /run/bassos-frontend-starts)"
} > /dev/console 2>&1
[ -e /run/test-again ] || { : > /run/test-again; exit; }
bassos-frontend set .
sed 's/^/TEST: boot log: /' "$BASSOS_CARD_ROOT/bassos-boot.log" > /dev/console
LAUNCH
	exit
fi
cat > /mnt/sdcard/System/launch_frontend.sh <<'LAUNCH'
read -r up _ < /proc/uptime
echo "TEST: the frontend started at $up s" > /dev/console
# frontend-session writes the kernel's part of the log 5 s after this.
sleep 7
sed 's/^/TEST: boot log: /' /mnt/sdcard/bassos-boot.log > /dev/console
echo "TEST: done" > /dev/console
exec sleep 100000
LAUNCH
CARD
chmod 755 "$rootfs/test-card"
sed -i 's|^::sysinit:/etc/init.d/rcS$|&\n::sysinit:/test-card|' "$rootfs/etc/inittab"
grep -q '^::sysinit:/test-card$' "$rootfs/etc/inittab"
(cd "$rootfs" && find . | cpio -o -H newc 2>/dev/null) | gzip -1 > /tmp/initrd.gz

machine() {
	timeout 120 qemu-system-aarch64 -M virt -cpu cortex-a55 -smp 4 -m 1024 -nographic -no-reboot \
		-kernel boot/vmlinuz-virt -initrd /tmp/initrd.gz \
		-append "console=ttyAMA0 rdinit=/init loglevel=4 bassos.test=$1" 2>&1 | tr -d '\r' > "/tmp/$1.log" || true
}
machine one &
machine two &
n=0
until [ "$n" = 120 ] || { grep -aq 'TEST: done' /tmp/one.log && grep -aq 'reboot: Restarting' /tmp/two.log; }; do
	sleep 1
	n=$((n + 1))
done
sleep 1
killall qemu-system-aarch64 2>/dev/null || true
wait

fail=
says() { grep -aq -- "$2" "/tmp/$1.log" || fail="${fail:-machine $1 did not say \"$2\"}"; }
says one 'TEST: the frontend started at'
says one 'TEST: boot log: .*Timeline: rcS started [0-9]'
says one 'TEST: boot log: .*Kernel: .*/init started [0-9]'
says one 'TEST: boot log: .*From power-on: [0-9.]* s before Linux'
says two 'TEST: started Second in /mnt/sdcard, key A Folder'
says two 'TEST: its card: System, the whole: Frontends System bassos-boot.log'
says two 'TEST: ends 1'
says two 'TEST: boot log: .*Frontend: Second, from Frontends/A Folder'
says two 'reboot: Restarting'
[ "$(grep -ac getty /tmp/one.log)" -le 1 ] || fail="${fail:-getty is started over and over}"
grep -ahE 'TEST:|panic|not found|Restarting' /tmp/one.log /tmp/two.log | head -60 || true
[ -z "$fail" ] || { echo "FAIL: $fail"; tail -30 /tmp/one.log; exit 1; }
echo "PASS: one frontend, and the chosen one of two"
