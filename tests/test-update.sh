#!/bin/sh
# bassos-update on a card image behind a loop device: installing, rolling back,
# deltas and downloading. "install" or "fetch" as an argument runs one half.
# Needs root, busybox, mkfs.vfat, mke2fs, lz4, curl and python3.
set -eu
part() { case "$PART" in all | "$1") ;; *) return 1 ;; esac; }
PART="${1:-all}"

HERE="$(cd "$(dirname "$0")/.." && pwd)"
[ "$(id -u)" = 0 ] || { echo "test-update: needs root (losetup, mount)" >&2; exit 2; }
BUSYBOX="$(command -v busybox)" || { echo "test-update: needs busybox" >&2; exit 2; }

T="$(mktemp -d)"
LOOP=
cleanup() {
	umount "$T/bootfs" 2>/dev/null || :
	[ -z "$LOOP" ] || losetup -d "$LOOP" 2>/dev/null || :
	rm -rf "$T"
}
trap cleanup EXIT HUP INT TERM

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

mkdir -p "$T/bin"
for a in sh awk df mktemp tar gunzip dd sha256sum blockdev cmp sed grep cut tr wc head cat mv cp rm mkdir sync sleep mount umount mountpoint; do
	ln -s "$BUSYBOX" "$T/bin/$a"
done
printf '#!/bin/sh\necho reboot >> "%s/reboots"\n' "$T" > "$T/bin/reboot-stub"
chmod 755 "$T/bin/reboot-stub"

SECTORS=$(((16 + 128 + 1024 + 128 + 64 + 1) * 2048))
truncate -s $((SECTORS * 512)) "$T/card.img"
eval "$(python3 "$HERE/build/mkgpt.py" "$T/card.img" "$SECTORS")"
LOOP="$(losetup -f --show -P "$T/card.img")"
[ -e "/sys/block/${LOOP#/dev/}/${LOOP#/dev/}p7" ] || partx -a "$LOOP" 2>/dev/null || :
for p in /sys/block/"${LOOP#/dev/}"/"${LOOP#/dev/}"p*; do
	[ -e "/dev/${p##*/}" ] || mknod "/dev/${p##*/}" b "$(cut -d: -f1 "$p/dev")" "$(cut -d: -f2 "$p/dev")" 2>/dev/null \
		|| [ -b "/dev/${p##*/}" ] || fail "could not make /dev/${p##*/}"
done
[ -b "${LOOP}p7" ] || fail "no ${LOOP}p7"
[ "$(blockdev --getsize64 "${LOOP}p7")" = $((512 * 1024 * 1024)) ] || fail "slot b is not 512 MiB"
ok "card with root slots a (p4) and b (p7)"

rand() { head -c "$2" /dev/urandom > "$1"; }

mkdir -p "$T/bootfs"
if grep -qw vfat /proc/filesystems; then
	mkfs.vfat -F 32 "${LOOP}p3" >/dev/null
	mount -t vfat "${LOOP}p3" "$T/bootfs"
	ok "boot partition: FAT, as on the device"
else
	mke2fs -q -F -t ext4 "${LOOP}p3" >/dev/null
	mount -t ext4 "${LOOP}p3" "$T/bootfs"
	ok "boot partition: ext4, as this kernel has no vfat"
fi
mkdir -p "$T/bootfs/a" "$T/bootfs/extlinux"
rand "$T/bootfs/a/Image" 300000
rand "$T/bootfs/a/rk3566-rgb30-v1.dtb" 4000
rand "$T/bootfs/a/rk3566-rgb30-v2.dtb" 4000
cp "$T/bootfs/a/rk3566-rgb30-v2.dtb" "$T/bootfs/a/rk3566-rgb30.dtb"   # a v2 board
( . "$HERE/overlay/usr/share/bassos/slots.sh" && extlinux_conf a Image ) > "$T/bootfs/extlinux/extlinux.conf"
size_before="$(wc -c < "$T/bootfs/extlinux/extlinux.conf")"
mkdir -p "$T/root-a" && echo a > "$T/root-a/which"
mke2fs -q -F -t ext4 -d "$T/root-a" "${LOOP}p4" >/dev/null

mkdir -p "$T/card" "$T/state"
release() { printf 'BASSOS_TARGET=rgb30\nBASSOS_VERSION=%s\nBASSOS_BUILD=%s\n' "$1" "$2" > "$T/release"; }
boots() { echo "root=/dev/mmcblk1p$1 rootfstype=ext4 rootwait ro init=/init" > "$T/cmdline"; }
payload() { # version build out [target]
	d="$T/p-$1-$2"; rm -rf "$d"; mkdir -p "$d/root"
	echo "$1" > "$d/root/which"
	truncate -s $((512 * 1024 * 1024)) "$d/rootfs.img"
	mke2fs -q -F -t ext4 -d "$d/root" "$d/rootfs.img" >/dev/null
	rand "$d/Image" 310000
	rand "$d/v1.dtb" 4100
	rand "$d/v2.dtb" 4100
	python3 "$HERE/tools/mkupdate.py" --rootfs "$d/rootfs.img" --kernel "$d/Image" \
		--dtb-v1 "$d/v1.dtb" --dtb-v2 "$d/v2.dtb" --version "$1" --build "$2" --out "$3" >/dev/null
	if [ -n "${4:-}" ]; then # another device's
		mkdir -p "$d/x" && (cd "$d/x" && tar -xf "$3" && sed -i "s/^target=.*/target=$4/" manifest \
			&& tar -cf "$3" manifest rootfs.img.gz Image rk3566-rgb30-v1.dtb rk3566-rgb30-v2.dtb)
	fi
}
update() { update_code "$@" || [ "$?" = 3 ]; }
update_code() {
	env PATH="$T/bin:$PATH" BASSOS_DISK="$LOOP" BASSOS_BOOTFS_DIR="$T/bootfs" BASSOS_CARD_DIR="$T/card" \
		BASSOS_UPDATE_STATE="$T/state" BASSOS_RELEASE_FILE="$T/release" BASSOS_CMDLINE="$T/cmdline" \
		BASSOS_SHARE="$HERE/overlay/usr/share/bassos" BASSOS_REBOOT="$T/bin/reboot-stub" \
		"$BUSYBOX" sh ${TRACE:+-x} "$HERE/overlay/usr/sbin/bassos-update" "$@"
}
slot_now() { ( . "$HERE/overlay/usr/share/bassos/slots.sh" && extlinux_slot "$T/bootfs/extlinux/extlinux.conf" ); }
reboots() { cat "$T/reboots" 2>/dev/null | wc -l; }
root_has() { # partition, expected /which
	got="$(debugfs -R "cat /which" "$1" 2>/dev/null)"
	[ "$got" = "$2" ] || fail "$1 holds root '$got', expected '$2'"
}

release 1.0.0 b1
boots 4

if part install; then
update apply
[ "$(slot_now)" = a ] && [ "$(reboots)" = 0 ] || fail "apply without a payload changed something"
ok "no payload, no change"

payload 1.0.1 b2 "$T/card/bassos-rgb30-1.0.1.bassupd"
cp "$T/card/bassos-rgb30-1.0.1.bassupd" "$T/kept-1.0.1.bassupd"
update status > "$T/status"
[ -z "${KEEP_STATUS:-}" ] || cp "$T/status" "$KEEP_STATUS"
grep -q "^payload: $T/card/bassos-rgb30-1.0.1.bassupd\$" "$T/status" && grep -q "WILL APPLY" "$T/status" \
	|| { cat "$T/status"; fail "status does not say it will apply"; }
grep -q "^slot:    a .*updates go to b" "$T/status" || { cat "$T/status"; fail "status slot line"; }
ok "status: WILL APPLY into slot b"

update apply
[ "$(slot_now)" = b ] || fail "extlinux.conf does not boot b: $(cat "$T/bootfs/extlinux/extlinux.conf")"
[ "$(wc -c < "$T/bootfs/extlinux/extlinux.conf")" = "$size_before" ] || fail "extlinux.conf changed length"
grep -q "root=/dev/mmcblk1p7 " "$T/bootfs/extlinux/extlinux.conf" && grep -q "^  LINUX /b/Image\$" "$T/bootfs/extlinux/extlinux.conf" \
	|| fail "extlinux.conf for b: $(cat "$T/bootfs/extlinux/extlinux.conf")"
root_has "${LOOP}p7" 1.0.1
root_has "${LOOP}p4" a
d="$T/p-1.0.1-b2"
cmp -s "$T/bootfs/b/Image" "$d/Image" && cmp -s "$T/bootfs/b/rk3566-rgb30-v1.dtb" "$d/v1.dtb" \
	&& cmp -s "$T/bootfs/b/rk3566-rgb30-v2.dtb" "$d/v2.dtb" || fail "slot b's boot files"
cmp -s "$T/bootfs/b/rk3566-rgb30.dtb" "$d/v2.dtb" || fail "the v2 board revision did not carry over"
[ ! -e "$T/bootfs/b.new" ] || fail "b.new left behind"
[ -f "$T/bootfs/a/Image" ] || fail "slot a's kernel is gone"
[ ! -e "$T/card/bassos-rgb30-1.0.1.bassupd" ] || fail "the payload was not removed"
[ "$(reboots)" = 1 ] || fail "no restart after the update"
grep -q "^slot=b\$" "$T/state/state" && grep -q "^restore=a\$" "$T/state/state" || fail "trial state"
ok "apply: root, kernel, device trees (v2 kept) in b, extlinux.conf switched in place, restarted"

boots 7
release 1.0.1 b2
for n in 1 2 3; do
	update boot-check
	grep -q "^attempts=$n\$" "$T/state/state" || fail "trial start $n not counted"
done
[ "$(slot_now)" = b ] || fail "rolled back too early"
code=0; update_code boot-check || code=$?
[ "$code" = 3 ] || fail "after the rollback rcS would go on (exit $code)"
[ "$(slot_now)" = a ] || fail "no rollback after three failed starts"
[ ! -f "$T/state/state" ] || fail "trial state left after rollback"
[ "$(reboots)" = 2 ] || fail "no restart after the rollback"
ok "trial: three starts counted, the fourth goes back to slot a"

boots 4
release 1.0.0 b1
cp "$T/kept-1.0.1.bassupd" "$T/card/bassos-rgb30-1.0.1.bassupd"
update status | grep -q "skipped: already installed" || fail "a rolled-back payload is offered again"
update apply
[ "$(slot_now)" = a ] && [ "$(reboots)" = 2 ] || fail "a rolled-back payload was installed again"
[ ! -e "$T/card/bassos-rgb30-1.0.1.bassupd" ] && [ ! -e "$T/card/bassos-rgb30-1.0.1.bassupd.old" ] \
	|| fail "a payload this card installed once was left on it: $(ls "$T/card")"
ok "a payload that was rolled back is not installed again"

payload 1.0.2 b3 "$T/card/bassos-rgb30-1.0.2.bassupd"
payload 1.0.3 b4 "$T/card-1.0.3.bassupd"
update apply
[ "$(slot_now)" = b ] || fail "1.0.2 did not go into b"
root_has "${LOOP}p7" 1.0.2
boots 7
release 1.0.2 b3
update boot-check
cp "$T/card-1.0.3.bassupd" "$T/card/bassos-rgb30-1.0.3 (1).bassupd"
r="$(reboots)"
update apply
[ "$(slot_now)" = b ] && [ "$(reboots)" = "$r" ] || fail "an update was installed during a trial"
root_has "${LOOP}p4" a
[ -f "$T/card/bassos-rgb30-1.0.3 (1).bassupd" ] || fail "the update that waited was not kept"
update confirm
[ ! -f "$T/state/state" ] || fail "confirm left the trial state"
update boot-check
[ "$(slot_now)" = b ] || fail "a confirmed slot was rolled back"
ok "confirm: the trial ends once a frontend runs, no rollback after"

update apply
[ "$(slot_now)" = a ] || fail "1.0.3 did not go into a"
root_has "${LOOP}p4" 1.0.3
root_has "${LOOP}p7" 1.0.2
grep -q "root=/dev/mmcblk1p4 " "$T/bootfs/extlinux/extlinux.conf" || fail "extlinux.conf for a"
cmp -s "$T/bootfs/a/rk3566-rgb30.dtb" "$T/p-1.0.3-b4/v2.dtb" || fail "v2 did not carry over from b to a"
boots 4
release 1.0.3 b4
update confirm
ok "the next update goes into a; b untouched"

payload 0.2.0 b5 "$T/card/bassos-rgb30-0.2.0.bassupd" rg35xx
payload 0.0.9 b6 "$T/card/bassos-rgb30-0.0.9.bassupd"
update status > "$T/status"
grep -q "rejected: built for rg35xx" "$T/status" || { cat "$T/status"; fail "another device's payload"; }
grep -q "skipped: not newer than the running 1.0.3" "$T/status" || { cat "$T/status"; fail "an older payload"; }
update apply
[ "$(slot_now)" = a ] || fail "a refused payload changed the slot"
[ -f "$T/card/bassos-rgb30-0.0.9.bassupd.old" ] && [ ! -e "$T/card/bassos-rgb30-0.0.9.bassupd" ] \
	|| fail "an older payload was not set aside as .old"
[ -f "$T/card/bassos-rgb30-0.2.0.bassupd" ] || fail "a refused payload was not left for its owner"
rm -f "$T/card/"*.bassupd "$T/card/"*.old
ok "another device's update is refused, an older one skipped"

payload 1.0.4 b7 "$T/card/bassos-rgb30-1.0.4.bassupd"
d="$T/p-1.0.4-b7"
mkdir -p "$d/y" && (cd "$d/y" && tar -xf "$T/card/bassos-rgb30-1.0.4.bassupd" \
	&& sed -i "s/^rootfs-sha256=.*/rootfs-sha256=$(printf '%064d' 0)/" manifest \
	&& tar -cf "$T/card/bassos-rgb30-1.0.4.bassupd" manifest rootfs.img.gz Image rk3566-rgb30-v1.dtb rk3566-rgb30-v2.dtb)
r="$(reboots)"
update apply || :
[ "$(slot_now)" = a ] || fail "a payload that read back wrong was booted"
[ ! -f "$T/state/state" ] || fail "a failed update left a trial"
[ "$(reboots)" = "$r" ] || fail "a failed update restarted"
root_has "${LOOP}p4" 1.0.3
[ -f "$T/card/bassos-rgb30-1.0.4.bassupd" ] || fail "a payload that failed once was not kept for another try"
ok "a root that does not read back as its SHA-256 is never booted"
update apply || :
[ "$(slot_now)" = a ] || fail "the second try changed the slot"
[ ! -e "$T/card/bassos-rgb30-1.0.4.bassupd" ] && [ -f "$T/card/bassos-rgb30-1.0.4.bassupd.failed" ] \
	|| fail "a payload that failed twice was not set aside"
update apply
[ "$(reboots)" = "$r" ] || fail "a payload set aside was tried again"
ok "an update that fails twice is renamed .failed and left alone"

payload 1.0.5 b7 "$T/card/bassos-rgb30-1.0.5.bassupd"
mkdir "$T/state/state"
update apply && fail "an update without a trial went through"
[ "$(slot_now)" = a ] && [ "$(reboots)" = "$r" ] || fail "switched without a trial"
rmdir "$T/state/state"; rm -f "$T/card/"*.bassupd
ok "an update whose trial cannot be written is not booted"

rm -f "$T/card/"*.failed
full() { # dir version build kernel-dir out
	python3 "$HERE/tools/mkupdate.py" --rootfs "$1/rootfs.img" --kernel "$4/Image" \
		--dtb-v1 "$4/v1.dtb" --dtb-v2 "$4/v2.dtb" --version "$2" --build "$3" --out "$5" >/dev/null
}
new_root() { # version: a root of its own in $T/p-<version>
	d="$T/p-$1"; rm -rf "$d"; mkdir -p "$d/root"
	echo "$1" > "$d/root/which"
	truncate -s $((512 * 1024 * 1024)) "$d/rootfs.img"
	mke2fs -q -F -t ext4 -d "$d/root" "$d/rootfs.img" >/dev/null
}
d3="$T/p-1.0.3-b4"
full "$d3" 1.0.3 b4 "$d3" "$T/full-1.0.3.bassupd"
new_root 1.0.5
full "$T/p-1.0.5" 1.0.5 b8 "$d3" "$T/full-1.0.5.bassupd"
python3 "$HERE/tools/mkdelta.py" --from "$T/full-1.0.3.bassupd" --to "$T/full-1.0.5.bassupd" \
	--out "$T/card/bassos-rgb30-1.0.5-from-1.0.3.bassupd" >/dev/null
tar -xOf "$T/card/bassos-rgb30-1.0.5-from-1.0.3.bassupd" manifest | grep -q "^boot-files=base$" \
	|| fail "a delta with the same kernel carries it"
[ "$(wc -c < "$T/card/bassos-rgb30-1.0.5-from-1.0.3.bassupd")" -lt $(($(wc -c < "$T/full-1.0.5.bassupd") / 4)) ] \
	|| fail "the delta is not much smaller than the full update"
update status > "$T/status"
grep -q "WILL APPLY" "$T/status" || { cat "$T/status"; fail "status does not apply a delta from the running root"; }
[ -f "$T/state/root-a" ] || fail "the running root's SHA-256 was not kept"
update apply
[ "$(slot_now)" = b ] || fail "the delta did not go into b"
root_has "${LOOP}p7" 1.0.5
root_has "${LOOP}p4" 1.0.3
cmp -s "$T/bootfs/b/Image" "$d3/Image" && cmp -s "$T/bootfs/b/rk3566-rgb30-v1.dtb" "$d3/v1.dtb" \
	&& cmp -s "$T/bootfs/b/rk3566-rgb30.dtb" "$d3/v2.dtb" || fail "slot b's boot files from slot a"
[ "$(cut -d' ' -f1 "$T/state/root-b")" = "$(tar -xOf "$T/full-1.0.5.bassupd" manifest | sed -n 's/^rootfs-sha256=//p')" ] \
	|| fail "the new root's SHA-256 was not kept at the commit"
[ ! -e "$T/card/bassos-rgb30-1.0.5-from-1.0.3.bassupd" ] || fail "the delta was not removed"
boots 7
release 1.0.5 b8
update confirm
ok "a delta: the running root copied, its changed chunks written, boot files from the running slot"

new_root 1.0.6
mkdir -p "$T/k6" && rand "$T/k6/Image" 320000 && rand "$T/k6/v1.dtb" 4200 && rand "$T/k6/v2.dtb" 4200
full "$T/p-1.0.6" 1.0.6 b9 "$T/k6" "$T/full-1.0.6.bassupd"
python3 "$HERE/tools/mkdelta.py" --from "$T/full-1.0.3.bassupd" --to "$T/full-1.0.6.bassupd" \
	--out "$T/card/bassos-rgb30-1.0.6-from-1.0.3.bassupd" >/dev/null
update status > "$T/status"
grep -q "rejected: a delta from 1.0.3, not from the system in slot b" "$T/status" \
	|| { cat "$T/status"; fail "a delta from another root is not refused"; }
r="$(reboots)"
update apply
[ "$(slot_now)" = b ] && [ "$(reboots)" = "$r" ] || fail "a delta from another root changed the card"
rm -f "$T/card/"*.bassupd
ok "a delta from another root is refused"

python3 "$HERE/tools/mkdelta.py" --from "$T/full-1.0.5.bassupd" --to "$T/full-1.0.6.bassupd" \
	--out "$T/card/bassos-rgb30-1.0.6-from-1.0.5.bassupd" >/dev/null
tar -xOf "$T/card/bassos-rgb30-1.0.6-from-1.0.5.bassupd" manifest | grep -q "^boot-files=payload$" \
	|| fail "a delta with a new kernel does not carry it"
update apply
[ "$(slot_now)" = a ] || fail "the delta from 1.0.5 did not go into a"
root_has "${LOOP}p4" 1.0.6
root_has "${LOOP}p7" 1.0.5
cmp -s "$T/bootfs/a/Image" "$T/k6/Image" && cmp -s "$T/bootfs/a/rk3566-rgb30.dtb" "$T/k6/v2.dtb" \
	|| fail "slot a's boot files from the delta"
ok "a delta with a new kernel and device trees brings them"

fi

if part fetch; then
boots 4
release 1.0.6 b9
rm -rf "$T/state"
mkdir "$T/state"
payload 1.0.7 b10 "$T/full-1.0.7.bassupd"
mkdir -p "$T/card/Frontends/One Two"
cp "$T/full-1.0.7.bassupd" "$T/card/Frontends/One Two/bassos-rgb30-1.0.7.bassupd"
update status > "$T/status"
grep -q "WILL APPLY" "$T/status" || { cat "$T/status"; fail "a payload in a frontend's folder is not seen"; }
rm -rf "$T/card/Frontends"

cat > "$T/github.py" <<'PY'
import http.server, json, os, sys
root, port_file = sys.argv[1:3]
R = "/repos/some/where/releases"
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body=b"", **headers):
        self.send_response(code)
        for k, v in headers.items(): self.send_header(k.replace("_", "-"), v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        if self.path == "/elsewhere/update":
            if self.headers["Authorization"] and "127.0.0.1" not in self.headers["Host"]: return self.send(400)
            data = open(root + "/update", "rb").read()
            at = int((self.headers["Range"] or "bytes=0-")[6:].split("-")[0])
            open(root + "/from", "a").write(f"{at}\n")
            return self.send(206 if at else 200, data[at:], Content_Range=f"bytes {at}-{len(data)-1}/{len(data)}")
        need = root + "/token"
        if os.path.exists(need) and self.headers["Authorization"] != "Bearer " + open(need).read(): return self.send(404)
        if self.path == R + "/latest":
            body = {"url": "x" + R + "/1", "name": "Bass OS", "body": 'Notes, with "name": "bassos.json", {and} [more]', "assets": [
                {"url": f"https://api.github.com{R}/assets/11", "id": 11, "name": "bassos-rgb30-1.0.7.bassupd", "uploader": {"url": "x"}},
                {"url": f"https://api.github.com{R}/assets/12", "id": 12, "name": "bassos.json", "uploader": {"url": "x"}}]}
            return self.send(200, json.dumps(body, indent=None if os.path.exists(root + "/compact") else 2).encode())
        if self.path == R + "/assets/12" and self.headers["Accept"] == "application/octet-stream":
            return self.send(200, open(root + "/list", "rb").read())
        if self.path == R + "/assets/11":
            return self.send(302, Location=f"http://localhost:{self.server.server_port}/elsewhere/update")
        self.send(404)
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
open(port_file, "w").write(str(s.server_port))
s.serve_forever()
PY
mkdir -p "$T/gh"
cp "$T/full-1.0.7.bassupd" "$T/gh/update"
list() {
	python3 - "$1" "$T/gh/update" "${2:-}" > "$T/gh/list" <<'PY'
import hashlib, json, sys
d = open(sys.argv[2], "rb").read()
name = f"bassos-rgb30-{sys.argv[1]}.bassupd"
f = {"name": "bassos-rgb30-1.0.7.bassupd", "sha256": sys.argv[3] or hashlib.sha256(d).hexdigest(), "size": len(d),
     "deltas": [{"name": "delta.bassupd", "sha256": "0" * 64, "size": 5, "from": "1.0.1"}]}
print(json.dumps({"bassos": {"version": sys.argv[1], "tag": "v" + sys.argv[1], "files": {"rgb30": f}}}, indent=2))
PY
}
python3 "$T/github.py" "$T/gh" "$T/port" &
GITHUB=$!
trap 'kill "$GITHUB" 2>/dev/null || :; cleanup' EXIT HUP INT TERM
until [ -s "$T/port" ]; do sleep 0.1; done
export BASSOS_UPDATE_API="http://127.0.0.1:$(cat "$T/port")"
echo 'BASSOS_REPOSITORY=some/where' >> "$T/release"
newer() {
	want=$1 rc=0
	shift
	update_code "$@" > "$T/said" 2>&1 || rc=$?
	[ "$rc" = "$want" ] || { cat "$T/said" "$T/boot.log" 2>/dev/null; fail "$* gave $rc, not $want"; }
}
size="$(wc -c < "$T/gh/update")"
list 1.0.7
newer 0 check
[ "$(cat "$T/said")" = "running: 1.0.6
available: 1.0.7 $size" ] || { cat "$T/said"; fail "check"; }
: > "$T/gh/compact"
newer 0 check
list 1.0.6
newer 1 check
grep -qx "available: none" "$T/said" || fail "check with nothing newer"
newer 1 fetch
[ -z "$(ls "$T/card")" ] || fail "fetch with nothing newer left something"
ok "check: newer, and not"

printf 'abc_123' > "$T/gh/token"
list 1.0.7
newer 2 check
grep -qx "trouble: no release to be found" "$T/said" || fail "a private release without a token"
printf 'abc_123 my token\r\n' > "$T/token"
newer 0 check --token "$T/token"
newer 2 check --tokens "$T/token"
ok "a token opens a release that is not public"

list 1.0.7 "$(printf 'x' | sha256sum | cut -d' ' -f1)"
newer 2 fetch --token "$T/token"
grep -qx "trouble: the download is damaged" "$T/said" && [ -z "$(ls "$T/card")" ] || fail "a damaged download"
list 1.0.7
: > "$T/gh/from"
head -c 1000 "$T/gh/update" > "$T/card/bassos-rgb30-1.0.7.bassupd.part"
echo old > "$T/card/bassos-rgb30-1.0.5.bassupd.part"
newer 0 fetch --token "$T/token"
[ "$(tail -n1 "$T/said")" = "ready: $T/card/bassos-rgb30-1.0.7.bassupd" ] && grep -qx "progress: $size $size" "$T/said" \
	|| { cat "$T/said"; fail "fetch"; }
[ "$(cat "$T/gh/from")" = 1000 ] || fail "the download did not go on where it was: $(cat "$T/gh/from")"
[ "$(ls "$T/card")" = bassos-rgb30-1.0.7.bassupd ] && cmp -s "$T/card/bassos-rgb30-1.0.7.bassupd" "$T/gh/update" || fail "what fetch left"
newer 0 fetch --token "$T/token"
[ "$(cat "$T/gh/from")" = 1000 ] || fail "it was fetched again"
r="$(reboots)"
update apply || :
[ "$(reboots)" -gt "$r" ] || fail "what was fetched is not installed"
ok "fetch: goes on where it was, checked, and installed at the next start"

kill "$GITHUB"
wait "$GITHUB" 2>/dev/null || :
release 1.0.6 b9
echo 'BASSOS_REPOSITORY=some/where' >> "$T/release"
newer 2 check
grep -qx "trouble: no answer from GitHub" "$T/said" || fail "no network"
ok "no network"
fi

echo "test-update: all passed"
