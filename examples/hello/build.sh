#!/bin/sh
# Builds the example into out/Hello, a folder for Frontends/ on the card.
set -eu
export MSYS_NO_PATHCONV=1
HERE=$(cd -- "$(dirname -- "$0")" && { pwd -W 2>/dev/null || pwd; })
docker build -q -t bassos-sdk - < "$HERE/../Dockerfile" >/dev/null
docker run --rm -v "$HERE/../..":/repo bassos-sdk sh -euc '
	cd /repo/examples/hello
	rm -rf out/Hello
	mkdir -p out/Hello
	cp -R card/. out/Hello/
	cp /repo/assets/boot.ttf out/Hello/
	cp /repo/assets/licenses/Lexend.txt out/Hello/boot.ttf.LICENSE.txt
	$CC -O2 -Wall -Wextra -Werror -o out/Hello/hello hello.c $(pkg-config --cflags --libs sdl2 SDL2_ttf) -lm
	file out/Hello/hello
'
