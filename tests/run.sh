#!/bin/sh
# Runs the tests side by side in a container. test-boot.sh is apart: it needs a
# built system.
set -eu

if [ "${1:-}" != inside ]; then
	ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
	export MSYS_NO_PATHCONV=1
	docker build -q -t bassos-test - >/dev/null <<-'IMAGE'
		FROM debian:trixie-slim
		RUN apt-get -qq update && apt-get -qq install -y --no-install-recommends \
			bsdextrautils busybox curl dosfstools e2fsprogs file gcc gdisk libc6-dev lz4 python3 util-linux
	IMAGE
	# Some use loop devices.
	exec docker run --rm --privileged -v /dev:/dev -v "$ROOT":/src:ro -w /src bassos-test sh tests/run.sh inside
fi

export BASSOS_TEST_SH="busybox sh" PYTHONDONTWRITEBYTECODE=1
run() {
	name=$*
	log=/tmp/$(echo "$name" | tr ' ' -).log
	if sh "tests/test-$1.sh" ${2:-} > "$log" 2>&1; then echo "ok      $name"; else mv "$log" "$log.failed"; echo "FAILED  $name"; fi
}
for t in tests/test-*.sh; do
	t=${t#tests/test-}
	case "$t" in
	boot.sh | update.sh) ;;
	*) run "${t%.sh}" & ;;
	esac
done
run update install &
run update fetch &
wait
for log in /tmp/*.failed; do
	[ -f "$log" ] || exit 0
	echo "== $log"
	cat "$log"
done
exit 1
