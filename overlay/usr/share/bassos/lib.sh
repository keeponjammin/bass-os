# Shared by the scripts of Bass OS. The start sources it, so it uses builtins
# where it can.
# The log is on the games partition; until that is mounted lines go to /data.
# "true", not ":", before a redirection that may fail: that would end the shell.
BASSOS_LOG_NAME=bassos-boot.log

# SDCARD is the card as the frontend sees it. When that is a folder in
# Frontends/, the whole partition is at WHOLE_CARD.
SDCARD="${BASSOS_SDCARD:-/mnt/sdcard}"
WHOLE_CARD="${BASSOS_WHOLE_CARD:-/run/bassos-card}"

card_root() {
	CARD_ROOT=$SDCARD
	[ ! -d "$WHOLE_CARD" ] || CARD_ROOT=$WHOLE_CARD
}

card_keep() {
	[ ! -d "$WHOLE_CARD" ] && [ -d "$SDCARD/Frontends" ] || return 0
	mkdir "$WHOLE_CARD" || return 0
	mount -o bind "$SDCARD" "$WHOLE_CARD" 2>/dev/null || rmdir "$WHOLE_CARD"
}

mounted() {
	while read -r _ mounted_at _; do
		[ "$mounted_at" != "$1" ] || return 0
	done < /proc/mounts
	return 1
} 2>/dev/null

log_early() {
	LOG=/data/$BASSOS_LOG_NAME
	true 2>/dev/null >> "$LOG" || LOG=/tmp/$BASSOS_LOG_NAME
}

log_card() {
	LOG=/tmp/$BASSOS_LOG_NAME
	card_root
	if mounted "$SDCARD" && true 2>/dev/null >> "$CARD_ROOT/$BASSOS_LOG_NAME"; then
		LOG=$CARD_ROOT/$BASSOS_LOG_NAME
	fi
}

log() {
	{ read -r now _ < /proc/uptime && printf '%s %s\n' "$now" "$*" >> "$LOG"; } 2>/dev/null || :
}

log_move_early() {
	[ "$LOG" = "$CARD_ROOT/$BASSOS_LOG_NAME" ] || return 0
	[ -s "/data/$BASSOS_LOG_NAME" ] || return 0
	{ cat "/data/$BASSOS_LOG_NAME" >> "$LOG" && rm -f "/data/$BASSOS_LOG_NAME"; } 2>/dev/null || :
}

# Keeps the last 256 KB of a log over 512 KB.
log_trim() {
	[ -f "$LOG" ] || return 0
	log_size="$(wc -c < "$LOG" 2>/dev/null)" || return 0
	[ "${log_size:-0}" -gt "${BASSOS_LOG_MAX:-524288}" ] || return 0
	{ tail -c "$((${BASSOS_LOG_MAX:-524288} / 2))" "$LOG" | sed 1d > "$LOG.new" \
		&& mv -f "$LOG.new" "$LOG"; } 2>/dev/null || rm -f "$LOG.new" 2>/dev/null
	return 0
}

pill() {
	[ -x /usr/bin/bassos-splash ] && /usr/bin/bassos-splash --important "$@" 2>/dev/null
	return 0
}
