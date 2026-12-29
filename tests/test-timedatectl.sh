#!/bin/sh
# timedatectl against a stand-in for bassos-ntp.
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
T="$here/overlay/usr/bin/timedatectl"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT

cat > "$W/bassos-ntp" <<'EOF'
#!/bin/sh
echo "$1" >> "$(dirname "$0")/calls"
EOF
chmod +x "$W/bassos-ntp"

export BASSOS_NTP_STATE_FILE="$W/ntp-enabled" BASSOS_NTP_SYNC_FILE="$W/synced" \
	BASSOS_NTP="$W/bassos-ntp" BASSOS_NTP_LOG="$W/log"
fail() { echo "FAIL: $*" >&2; exit 1; }
calls() { sleep 1; tr '\n' ' ' < "$W/calls" 2>/dev/null || :; }

[ "$(sh "$T" show -p NTP --value)" = no ] || fail "no state file should read no"
sh "$T" set-ntp yes
[ "$(cat "$W/ntp-enabled")" = yes ] || fail "set-ntp yes did not write yes"
[ "$(sh "$T" show -p NTP --value)" = yes ] || fail "show after set-ntp yes"
[ "$(calls)" = "run " ] || fail "set-ntp yes should start bassos-ntp, calls: $(calls)"
[ "$(sh "$T" show --property=NTP)" = NTP=yes ] || fail "show --property=NTP"
[ "$(sh "$T" show -p NTPSynchronized --value)" = no ] || fail "not synchronized yet"
touch "$W/synced"
[ "$(sh "$T" show -p NTPSynchronized --value)" = yes ] || fail "synchronized"
sh "$T" set-ntp no
[ "$(cat "$W/ntp-enabled")" = no ] || fail "set-ntp no did not write no"
[ "$(calls)" = "run stop " ] || fail "set-ntp no should stop bassos-ntp, calls: $(calls)"
if sh "$T" set-ntp maybe 2>/dev/null; then fail "set-ntp maybe should fail"; fi
if sh "$T" set-time "2020-01-01" 2>/dev/null; then fail "set-time should fail"; fi
[ "$(cat "$W/ntp-enabled")" = no ] || fail "a failed call changed the setting"
echo "timedatectl OK"
