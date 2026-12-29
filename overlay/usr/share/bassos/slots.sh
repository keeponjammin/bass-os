# The two root slots: a is p4, b is p7. The kernel and device trees of each are
# on p3, in /a and /b, and extlinux.conf names the one that boots.
SLOT_DISK="${BASSOS_DISK:-/dev/mmcblk1}"
case "$SLOT_DISK" in
*[0-9]) SLOT_SEP=p ;;
*) SLOT_SEP= ;;
esac

slot_number() {
	case "$1" in
	a) echo 4 ;;
	b) echo 7 ;;
	*) return 1 ;;
	esac
}

slot_part() {
	n="$(slot_number "$1")" || return 1
	echo "${SLOT_DISK}${SLOT_SEP}${n}"
}

slot_other() {
	case "$1" in
	a) echo b ;;
	b) echo a ;;
	*) return 1 ;;
	esac
}

active_slot() {
	read_active_slot
	echo "$SLOT_ACTIVE"
}

read_active_slot() {
	SLOT_ACTIVE=a
	read -r slot_cmdline 2>/dev/null < "${BASSOS_CMDLINE:-/proc/cmdline}"
	for word in $slot_cmdline; do
		case "$word" in
		root=*p7) SLOT_ACTIVE=b; break ;;
		root=*) break ;;
		esac
	done
	case "$SLOT_ACTIVE" in
	b) SLOT_ACTIVE_PART="${SLOT_DISK}${SLOT_SEP}7" ;;
	*) SLOT_ACTIVE_PART="${SLOT_DISK}${SLOT_SEP}4" ;;
	esac
}

# Both slots' files have the same length, so bassos-update can overwrite one in
# place.
extlinux_conf() {
	n="$(slot_number "$1")" || return 1
	cat <<EOF
DEFAULT BassOS
LABEL BassOS
  LINUX /$1/$2
  FDT /$1/rk3566-rgb30.dtb
  APPEND root=/dev/mmcblk1p$n rootfstype=ext4 rootwait ro init=/init console=ttyFIQ0 quiet loglevel=3 logo.nologo vt.global_cursor_default=0 consoleblank=0
EOF
}

extlinux_slot() {
	sed -n 's|^  FDT /\([ab]\)/rk3566-rgb30\.dtb$|\1|p' "$1" 2>/dev/null | head -n1
}
