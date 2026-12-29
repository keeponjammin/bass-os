# The frontends on the card. KEY is the name of the folder in Frontends/, or "."
# for one at the top of the card.
# The last pick, and how many frontends there were then.
CHOICE="${BASSOS_CHOICE:-/data/frontend}"
RUN="${BASSOS_RUN:-/run}"
MENU="${BASSOS_MENU:-/usr/bin/bassos-menu}"
RUNNING=$RUN/bassos-frontend
ASKED=$RUN/bassos-menu
# When the last one started, and how often in a row one ended within QUICK s.
STARTS=$RUN/bassos-frontend-starts
QUICK=20
QUICK_MOST=3

# Sets KEY, NAME and READY for the frontend in folder $1.
frontend_about() {
	NAME= READY=
	[ -f "$1/System/launch_frontend.sh" ] || return 1
	if [ "$1" = "$CARD_ROOT" ]; then KEY=.; else KEY=${1##*/}; fi
	if [ -f "$1/System/frontend.conf" ]; then
		while IFS='=' read -r about_key about || [ -n "$about_key" ]; do
			# Files from Windows end their lines with a carriage return.
			about=${about%"$(printf '\r')"}
			case "$about_key" in
			name) NAME=$about ;;
			ready) READY=$about ;;
			esac
		done < "$1/System/frontend.conf"
	fi
	[ -n "$NAME" ] || { [ "$KEY" = . ] && NAME="On the card itself" || NAME=$KEY; }
}

# frontend_known KEY KEY NAME [KEY NAME...]
frontend_known() {
	known=$1
	shift
	while [ "$#" -ge 2 ]; do
		[ "$1" != "$known" ] || { known_name=$2; return 0; }
		shift 2
	done
	return 1
}

frontend_remember() { { printf '%s\n%s\n' "$1" "$2" > "$CHOICE"; } 2>/dev/null || :; }

frontend_count_ends() {
	started= QUICK_ENDS=0
	[ -f "$STARTS" ] || return 0
	{ read -r started; read -r QUICK_ENDS; } < "$STARTS"
	if [ $((${1%%.*} - ${started:-0})) -lt "$QUICK" ]; then
		QUICK_ENDS=$((${QUICK_ENDS:-0} + 1))
	else
		QUICK_ENDS=0
	fi
}

frontend_starts_now() { printf '%s\n%s\n' "${1%%.*}" "$QUICK_ENDS" > "$STARTS"; }

# frontend_pick LOOK KEY NAME [KEY NAME...]: sets PICK, fails to switch off. The
# menu comes up for a new frontend, a pick that is gone, a held SELECT (when LOOK
# is set), a frontend that asked for it or one that keeps stopping.
frontend_pick() {
	look=$1
	shift
	count=$(($# / 2)) last= last_count= why= message=
	[ ! -f "$CHOICE" ] || { read -r last; read -r last_count; } < "$CHOICE"
	case "$last_count" in '' | *[!0-9]*) last_count=0 ;; esac
	PICK=$1
	if [ "$count" = 1 ]; then
		# bassos-mounts reads it to know what to read ahead.
		[ "$PICK" = "${last:-.}" ] && [ "$last_count" -le 1 ] || frontend_remember "$PICK" 1
		return 0
	fi
	if frontend_known "$last" "$@"; then
		PICK=$last
		if [ -e "$ASKED" ]; then
			why="the frontend asked for it"
		elif [ "$QUICK_ENDS" -ge "$QUICK_MOST" ]; then
			why="$known_name ended $QUICK_ENDS times within $QUICK s"
			message="$known_name KEEPS STOPPING"
		elif [ "$count" -gt "$last_count" ]; then
			why="there is a new one"
		elif [ -n "$look" ] && "$MENU" held; then
			why="SELECT is held"
		fi
	else
		why="nothing was picked before"
	fi
	rm -f "$ASKED"
	if [ -n "$why" ]; then
		log "Frontend menu: $why"
		picked="$("$MENU" choose "$message" "$PICK" "$@")"
		case "$?" in
		0) PICK=$picked QUICK_ENDS=0 ;;
		3) return 1 ;;
		*) log "The menu did not work; starting $PICK" ;;
		esac
	fi
	[ "$PICK" = "$last" ] && [ "$count" = "$last_count" ] || frontend_remember "$PICK" "$count"
	return 0
}
