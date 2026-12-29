#!/bin/sh
# Downloads the dArkOS release Bass OS is made from into work/download/.
set -eu
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/build/common.sh"

URL=https://github.com/christianhaitian/dArkOS/releases/download/v11172026
PARTS='2a6a3f907b1826132c2f72c43e5cd4a03d1b01f6812557a5598a7aeb6238a197 dArkOS_RGB30_trixie_11182026.img.7z.001
1750515986192984c6012d48805e8efa48c99b25b257749726aac1577857cec7 dArkOS_RGB30_trixie_11182026.img.7z.002'

mkdir -p "$WORK/download"
cd "$WORK/download"
echo "$PARTS" | while read -r sum name; do
	[ ! -f "$name" ] || [ "$(digest "$name")" != "$sum" ] || continue
	echo "downloading $name"
	curl -fL --retry 3 --retry-delay 5 -o "$name.part" "$URL/$name"
	[ "$(digest "$name.part")" = "$sum" ] || { echo "$name: wrong SHA-256" >&2; exit 1; }
	mv "$name.part" "$name"
done
