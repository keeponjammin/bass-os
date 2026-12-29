Your RGB30, with Bass OS
========================

This is the games partition of the card. Bass OS is only the system: it starts
a frontend that is on this partition, and comes without one.

A frontend
----------

A frontend is a folder in Frontends, or it is at the top of this partition.
Without any the screen says NO FRONTEND ON THE CARD. Put one on after the first
start: that start formats this partition. Games and pictures go where the
frontend wants them, mostly in Games; one in Frontends has its own there.

With more than one, hold SELECT while the RGB30 starts to choose. Otherwise the
one you chose last starts.

Settings
--------

Edit bassos.conf here, then restart.

Boot log
--------

Each start appends to bassos-boot.log here, with how long it took to reach
the frontend and where that time went.

System updates
--------------

Copy a bassos-rgb30-<version>.bassupd here and restart, or let the frontend get
it if it can. It is installed on the way up, a minute with UPDATING SYSTEM on
the screen. The frontend stays as it is. If the new version does not get as far
as the frontend three times, the RGB30 goes back to the old one by itself.

Startup sound
-------------

Copy startup_sound.wav here (48 kHz stereo, 16-bit PCM) to play it once while
the RGB30 starts. Delete it to turn the sound off.
