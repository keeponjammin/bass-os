# Sourced by the scripts in this folder, with ROOT set.
export MSYS_NO_PATHCONV=1  # Git Bash on Windows would rewrite the containers' paths
WORK=$ROOT/work
VERSION=$(tr -d ' \r\n' < "$ROOT/VERSION")
BUILD=$(cd "$ROOT" && git describe --always --dirty 2>/dev/null || echo unknown)
case $(uname -m) in
arm64 | aarch64) HOST_PLATFORM=linux/arm64 ;;
*) HOST_PLATFORM=linux/amd64 ;;
esac

digest() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1; }

# The SHA-256 of every source of a part. It is kept beside what was built, so
# nothing stale ends up in an image.
stamp() {
	(
		cd "$ROOT"
		case "$1" in
		harvest) set -- build/fetch.sh build/unpack.sh build/harvest.* ;;
		programs) set -- build/programs.sh src/* src/adbd-patches/* ;;
		kernel) set -- build/kernel.sh build/toolchain.sh kernel/* kernel/patches/* ;;
		uboot) set -- build/uboot.sh build/toolchain.sh uboot/* uboot/patches/* ;;
		*) echo "no part $1" >&2; exit 2 ;;
		esac
		for f; do [ ! -f "$f" ] || echo "$f $(digest "$f")"; done
	)
}

current() { stamp "$1" | cmp -s - "$WORK/$1/stamp"; }

need() {
	for part; do
		current "$part" || { echo "work/$part is missing or out of date: sh build/$part.sh" >&2; exit 1; }
	done
}
