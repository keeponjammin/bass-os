#!/bin/sh
# The start scripts against stand-ins for sysfs, configfs, ip and ntpd.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
O="$here/overlay"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

S="$W/sys"
mkdir -p "$S/class/udc/fcc00000.dwc3" "$S/kernel/config/usb_gadget"
export BASSOS_SYS_ROOT="$S" BASSOS_FFS_DIR="$W/ffs"
G="$S/kernel/config/usb_gadget/g1"
sh "$O/usr/sbin/usb-gadget-adb" setup
[ "$(cat "$G/UDC")" = fcc00000.dwc3 ] || fail "setup did not bind the gadget"
echo > "$G/UDC"
sh "$O/usr/sbin/usb-gadget-adb" watch-once || fail "watch-once with a gadget should go on"
[ "$(cat "$G/UDC")" = fcc00000.dwc3 ] || fail "watch-once did not bind the gadget again"
if BASSOS_DISABLE_ADB=1 sh "$O/usr/sbin/usb-gadget-adb" watch-once; then fail "the watch should end with adb off"; fi
echo $$ > "$W/adb.pid"
BASSOS_ADB_RUNS="$W/adb.pid" timeout 5 sh "$O/usr/sbin/usb-gadget-adb" run || fail "a second watch did not end"
rm -rf "$G/functions/ffs.adb"
if sh "$O/usr/sbin/usb-gadget-adb" watch-once; then fail "the watch should end without a gadget"; fi
unset BASSOS_SYS_ROOT BASSOS_FFS_DIR
echo "usb-gadget-adb OK"

printf '#!/bin/sh\nread -r p; echo "\\$6\\$salt\\$$p"\n' > "$W/mkpasswd"
chmod +x "$W/mkpasswd"
printf 'root:*:1:0:99999:7:::\n' > "$W/shadow"
cfg() { BASSOS_RUN="$W/run" BASSOS_SHADOW="$W/shadow" BASSOS_HOSTNAME_BIN=true \
	BASSOS_MKPASSWD="$W/mkpasswd" sh "$O/usr/sbin/bassos-config" "$@"; }
printf ' hostname = my-rgb30 \r\n# a comment\nmdns=false # off\nssh_password= p#ss \nhostname=-bad\nmdns=maybe\n' > "$W/bassos.conf"
cfg "$W/bassos.conf"
[ "$(cat "$W/run/hostname")" = rgb30 ] || fail "an invalid hostname later should give the default: $(cat "$W/run/hostname")"
grep -qx 'mdns=true' "$W/run/bassos.conf" || fail "an invalid mdns later should give the default"
grep -q '^root:\$6\$salt\$p#ss:' "$W/run/shadow" || fail "the password, with its #, did not reach shadow: $(cat "$W/run/shadow")"
! grep -q 'p#ss' "$W/run/bassos.conf" || fail "the password is in bassos.conf"
printf 'hostname=my-rgb30\nmdns=false\n' > "$W/bassos.conf"
cfg "$W/bassos.conf"
[ "$(cat "$W/run/hostname")" = my-rgb30 ] && grep -qx 'mdns=false' "$W/run/bassos.conf" \
	&& grep -qx 'root:\*:1:0:99999:7:::' "$W/run/shadow" || fail "plain settings"
cfg
[ "$(cat "$W/run/hostname")" = rgb30 ] || fail "no file should give the defaults"
printf '#!/bin/sh\nexit 1\n' > "$W/mkpasswd"
printf 'hostname=my-rgb30\nssh_password=secret\n' > "$W/bassos.conf"
rm -rf "$W/run"
cfg "$W/bassos.conf" 2>/dev/null || fail "a password that cannot be hashed failed the start"
grep -qx 'root:\*:1:0:99999:7:::' "$W/run/shadow" || fail "no hash should lock root: $(cat "$W/run/shadow")"
[ "$(cat "$W/run/hostname")" = my-rgb30 ] || fail "no hash lost the hostname"
echo "bassos-config OK"

B="$W/boost"
mkdir -p "$B/devices/system/cpu/cpufreq/policy0" "$B/class/devfreq/dmc" "$B/class/devfreq/fde60000.gpu" \
	"$B/block/mmcblk1/queue"
echo schedutil > "$B/devices/system/cpu/cpufreq/policy0/scaling_governor"
echo dmc_ondemand > "$B/class/devfreq/dmc/governor"
echo simple_ondemand > "$B/class/devfreq/fde60000.gpu/governor"
echo 128 > "$B/block/mmcblk1/queue/read_ahead_kb"
boost() { BASSOS_SYS="$B" BASSOS_BOOST_SAVED="$W/boost.saved" sh "$O/usr/sbin/bassos-boost" "$1"; }
govs() { cat "$B/devices/system/cpu/cpufreq/policy0/scaling_governor" "$B/class/devfreq/dmc/governor" \
	"$B/class/devfreq/fde60000.gpu/governor" | tr '\n' ' '; }
boost on
[ "$(govs)" = "performance performance performance " ] || fail "on: $(govs)"
boost on
boost off
[ "$(govs)" = "schedutil dmc_ondemand simple_ondemand " ] || fail "off should restore, got: $(govs)"
[ "$(cat "$B/block/mmcblk1/queue/read_ahead_kb")" = 512 ] || fail "off should raise the read-ahead"
boost off
[ "$(govs)" = "schedutil dmc_ondemand simple_ondemand " ] || fail "a second off changed something"
boost on
mv "$W/boost.saved" "$W/boost.saved.taken"
boost off
[ "$(govs)" = "performance performance performance " ] || fail "off undid a boost something else took over: $(govs)"
echo "bassos-boost OK"

i=0
while [ "$i" -lt 400 ]; do echo "$i a line of the boot log, as long as they come"; i=$((i + 1)); done > "$W/boot.log"
trim() { ( . "$O/usr/share/bassos/lib.sh"; LOG="$W/boot.log"; BASSOS_LOG_MAX="$1"; log_trim ); }
before="$(wc -c < "$W/boot.log")"
trim 1000000
[ "$(wc -c < "$W/boot.log")" = "$before" ] || fail "a log under the limit was cut"
trim 8000
[ "$(wc -c < "$W/boot.log")" -le 4000 ] || fail "a log over the limit was not cut: $(wc -c < "$W/boot.log")"
[ "$(tail -n1 "$W/boot.log")" = "399 a line of the boot log, as long as they come" ] || fail "the cut lost the last line"
head -n1 "$W/boot.log" | grep -q '^[0-9]* a line of the boot log, as long as they come$' || fail "the cut left half a line first"
[ ! -e "$W/boot.log.new" ] || fail "the cut left its work file"
echo "boot log OK"

D="$W/dhcp"
mkdir -p "$D/bin"
printf '#!/bin/sh\necho "$*" >> "%s/calls"\n[ "$*" != "-4 addr show dev wlan0" ] || cat "%s/addr" 2>/dev/null\nexit 0\n' \
	"$D" "$D" > "$D/bin/ip"
chmod +x "$D/bin/ip"
dhcp() { PATH="$D/bin:$PATH" BASSOS_RESOLV="$D/resolv.conf" BASSOS_MDNS=/nonexistent interface=wlan0 \
	ip=192.168.1.7 mask=24 router=192.168.1.1 dns="192.168.1.1 9.9.9.9" domain=lan \
	sh "$O/usr/share/udhcpc/default.script" "$1"; }
dhcp bound
grep -qx -- '-4 addr flush dev wlan0' "$D/calls" && grep -qx 'addr add 192.168.1.7/24 dev wlan0' "$D/calls" \
	&& grep -qx 'route replace default via 192.168.1.1 dev wlan0' "$D/calls" || fail "bound: $(cat "$D/calls")"
[ "$(tr '\n' ' ' < "$D/resolv.conf")" = "search lan nameserver 192.168.1.1 nameserver 9.9.9.9 " ] \
	|| fail "resolv.conf: $(cat "$D/resolv.conf")"
echo '    inet 192.168.1.7/24 brd 192.168.1.255 scope global wlan0' > "$D/addr"
: > "$D/calls"
dhcp renew
! grep -q 'flush\|addr add' "$D/calls" || fail "a renewal of the same address flushed it: $(cat "$D/calls")"
grep -qx 'route replace default via 192.168.1.1 dev wlan0' "$D/calls" || fail "a renewal left the route out"
echo '    inet 192.168.1.9/24 brd 192.168.1.255 scope global wlan0' > "$D/addr"
dhcp renew
grep -q 'flush' "$D/calls" && grep -q 'addr add 192.168.1.7/24' "$D/calls" || fail "a new address was not set"
echo "DHCP script OK"

N="$W/ntp"
mkdir -p "$N"
printf '#!/bin/sh\necho started >> "%s/ntpd-starts"\necho $$ > "%s/ntpd.pid"\nexec sleep 30\n' "$N" "$N" > "$N/ntpd"
chmod +x "$N/ntpd"
printf 'Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\n' > "$N/routes"
echo 'nameserver 9.9.9.9' > "$N/resolv.conf"
echo yes > "$N/enabled"
ntp() { BASSOS_NTP_STATE_FILE="$N/enabled" BASSOS_NTP_SYNC_FILE="$N/synced" BASSOS_NTP_LOCK="$N/lock" \
	BASSOS_NTP_PID="$N/pid" BASSOS_NTPD="$N/ntpd" BASSOS_NTP_ROUTES="$N/routes" \
	BASSOS_NTP_RESOLV="$N/resolv.conf" sh "$O/usr/sbin/bassos-ntp" "$@"; }
ntp run &
sleep 1
[ -s "$N/pid" ] && [ ! -e "$N/ntpd-starts" ] || fail "ntpd started without a default route"
first="$(cat "$N/pid")"
ntp stop
! kill -0 "$first" 2>/dev/null || fail "stop returned with the supervisor still there"
printf 'wlan0\t00000000\t0101A8C0\t0003\t0\t0\t0\t00000000\n' >> "$N/routes"
ntp run &
sleep 1
[ -s "$N/pid" ] && [ "$(cat "$N/pid")" != "$first" ] || fail "a run right after stop left no supervisor"
[ "$(cat "$N/ntpd-starts")" = started ] || fail "ntpd was not started with a default route"
ntp run
[ "$(cat "$N/ntpd-starts")" = started ] || fail "a second run started a second ntpd"
ntp stop
sleep 1
[ ! -e "$N/pid" ] || fail "stop left the pid file"
! kill -0 "$(cat "$N/ntpd.pid")" 2>/dev/null || fail "stop left ntpd running"
echo "bassos-ntp OK"
