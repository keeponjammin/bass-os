#!/bin/sh
# Bass OS runs this with /bin/sh, as root, once the machine is up. When it ends
# it is run again. What it prints goes to /tmp/frontend.log.
cd "$BASSOS_FRONTEND_ROOT" || exit 1
export SDL_GAMECONTROLLERCONFIG_FILE=/usr/share/bassos/gamecontrollerdb.txt
# Through the loader: a program on the card may lack its executable bit.
exec /lib/ld-linux-aarch64.so.1 ./hello
