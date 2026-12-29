# Bass OS

A small Linux for the Powkiddy RGB30 that starts a frontend (a game launcher) and
stays out of its way. It gets from the loader to the frontend in one to two seconds,
updates itself safely, and can hold several frontends on one card.

Bass OS is only the system. It comes without a frontend, emulators or games: it is a
base for people who want to make a frontend for the RGB30, or bring one over. The
releases have a small example, `Hello`, to see it work.

## Install

1. Write `bassos-rgb30-<version>.img.xz` from the
   [latest release](https://github.com/keeponjammin/bass-os/releases/latest) to a
   microSD card with balenaEtcher or Raspberry Pi Imager. This erases the card.
2. Put the card in the RGB30 and turn it on. The first start makes the games
   partition as large as the card. The screen then says NO FRONTEND ON THE CARD.
3. Turn it off, put the card in a computer and copy a frontend to the drive called
   `BASSOS`, in a folder named `Frontends`. For the example, unpack `Hello.zip` there,
   so that there is a `Frontends/Hello`.
4. Put the card back and turn it on.

## Use

**Several frontends.** Bass OS starts the one you chose last. Hold SELECT while the
RGB30 starts to choose another. The menu also comes up when there is a new frontend
on the card, and when one keeps stopping.

**Charging.** The RGB30 switches itself on when a cable goes in. Bass OS then shows
only the battery. The power button starts the frontend; pulling the cable switches
the RGB30 off.

**Settings.** `bassos.conf` on the card has the name on the network and a password
for SSH and SFTP. Without a password nobody can log in over the network. `adb` over
USB always works, as root.

**Startup sound.** Put a `startup_sound.wav` (48 kHz stereo, 16-bit) on the card.

**Updates.** Copy a `.bassupd` from the releases to the card and restart, or let your
frontend fetch it. Frontends, games and settings stay as they are. The card has room
for two systems: an update goes into the one that is not running, and when a frontend
does not run on it within three starts, the RGB30 goes back to the old one.

**When something is wrong,** `bassos-boot.log` on the card says what each start did.
Please add it to an [issue](https://github.com/keeponjammin/bass-os/issues).

Known problem: during testing the screen was black or garbled after a few starts.
Its timing has been made more careful since, and it has not come back, but the
cause is not certain. Turning the RGB30 off and on helps.

## Make a frontend

[`examples/hello`](examples/hello) is a small frontend that uses everything below.
What this section describes stays the same between versions.

### The machine

| | |
|---|---|
| Screen | 720x720, never turned. Brightness is 0-255 in `/sys/class/backlight/backlight/brightness` |
| Processor | RK3566, four Cortex-A55 cores, 1 GB of memory. Programs are aarch64; 32-bit ones do not run |
| Graphics | Mali-G52: OpenGL ES 3.2 and EGL on GBM. No X11 or Wayland |
| System | Linux 5.10, glibc 2.41, BusyBox. No bash and no Python |
| Libraries | SDL2 2.32 for KMSDRM, with SDL2_image, SDL2_ttf, SDL2_mixer and SDL2_gfx |

### The folder

    Frontends/Hello/
      System/launch_frontend.sh     what Bass OS starts
      System/frontend.conf          its name (optional)
      System/warm.txt               files to read ahead (optional)
      ...                           the rest is yours

While a frontend runs, its folder is the whole card to it, at `/mnt/sdcard`. So a
frontend that expects a card of its own needs no changes, and two frontends do not get
in each other's way. One frontend may also be at the top of the card, with its
`System` folder there.

`launch_frontend.sh` is run by `/bin/sh`, as root, in that folder. When it ends it is
started again. What it prints goes to `/tmp/frontend.log`.

`frontend.conf` has these lines:

- `name=Hello`: the name in the menu, in ASCII.
- `ready=signal`: the frontend makes the file `/run/bassos-ready` once its first
  picture is there. Without this line Bass OS takes ten seconds of running as proof
  that a new system works.

`warm.txt` names files in the folder, one on each line, that are read into memory
while Linux is still starting: the program and what it opens first. At most 32 MB.

These variables are set:

| | |
|---|---|
| `BASSOS_FRONTEND_ROOT` | the frontend's folder, `/mnt/sdcard` |
| `BASSOS_CARD_ROOT` | the whole card, for what frontends share |
| `BASSOS_FRONTEND` | the name in the menu |
| `BASSOS_VERSION` | the version of Bass OS |
| `BASSOS_DEVICE`, `BASSOS_PLATFORM` | `rgb30`, `rk3566` |

A frontend may write in its folder, in `/tmp` and `/run` (memory), and in `/data`, a
small partition for what belongs to the machine. The rest is read-only.

### Buttons

Look for the evdev devices by name: `retrogame_joypad`, `gpio-keys` (volume, 114 and
115) and `rk805 pwrkey` (power, 116). Volume and power do nothing by themselves.

| Button | Code | Button | Code |
|---|---|---|---|
| A (right) | 305 | Up, Down | 544, 545 |
| B (bottom) | 304 | Left, Right | 546, 547 |
| X | 307 | Select, Start | 314, 315 |
| Y | 308 | L3, R3 | 317, 318 |
| L1, R1 | 310, 311 | Left stick | `ABS_X`, `ABS_Y` |
| L2, R2 | 312, 313 | Right stick | `ABS_RX`, `ABS_RY` |

For SDL's game controllers:

    export SDL_GAMECONTROLLERCONFIG_FILE=/usr/share/bassos/gamecontrollerdb.txt

### Sound, battery and Wi-Fi

- Sound is ALSA's default device, 48 kHz stereo. The mixer's `Playback Path` is the
  output: `amixer -q cset name='Playback Path' SPK`, or `HP` for headphones. Bass OS
  does not switch it.
- The battery is in `/sys/class/power_supply/battery`. A cable is in when `online` of
  `ac` or `usb` beside it is 1.
- Wi-Fi is `wlan0`, there a moment after the frontend starts. Connect with
  `wpa_supplicant`, then `udhcpc -i wlan0 -S -b`.
- `timedatectl set-ntp yes` sets the clock over the network, from then on at every
  start. The time zone is the name in `/data/timezone`, such as `Europe/Amsterdam`.

### Commands

| | |
|---|---|
| `bassos-off` | switches off; end the frontend after it |
| `bassos-frontend list` | the frontends, each as key, tab, name |
| `bassos-frontend current` | the key of this one |
| `bassos-frontend set KEY` | another one from now on; end the frontend after it |
| `bassos-frontend menu` | the menu; end the frontend after it |
| `bassos-update check` | `available: VERSION SIZE` or `available: none` |
| `bassos-update fetch` | downloads it, with lines of `progress: BYTES SIZE`; the next start installs it |

`check` and `fetch` exit with 0 when there is an update, 1 when there is none and 2
when something is wrong, with a line `trouble: WHY`.

There is no sleep: the RGB30 is on or off.

### Build and try it

    sh examples/hello/build.sh
    adb push examples/hello/out/Hello /run/bassos-card/Frontends/
    adb reboot

[`examples/Dockerfile`](examples/Dockerfile) has the compiler and libraries for it.

## Build Bass OS

You need Docker, 40 GB of disk space and a POSIX shell (Git Bash on Windows).

    sh build.sh

This downloads dArkOS (3.3 GB), takes what is needed from it, builds the rest and puts
the image and the update in `work/release/`. After a change only the parts it touches
are built again.

    sh tests/run.sh          # everything that runs without an RGB30
    sh tests/test-boot.sh    # starts the built system in QEMU

| | |
|---|---|
| `build/` | a script for each part, and the list of what comes from dArkOS |
| `kernel/`, `uboot/` | the configuration and patches |
| `src/` | the programs: start screen, menu, charging screen, mounts, reading ahead |
| `overlay/` | the scripts and settings, as they are in the system |
| `tools/` | what makes the images and updates |

To let your own version update from your own releases, build it with
`BASSOS_REPOSITORY=you/your-repository`, and make the files for a release with
`tools/release.sh`.

## Credits and licences

Bass OS is built on [dArkOS](https://github.com/christianhaitian/dArkOS) by
christianhaitian: the [kernel](https://github.com/christianhaitian/kernel_5_10_226) and
[U-Boot](https://github.com/christianhaitian/rk356x-uboot) sources, the device trees,
the graphics driver and the libraries are from there.

Also in it: [BusyBox](https://busybox.net), [Dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html),
[curl](https://curl.se), [OpenSSH](https://www.openssh.com)'s sftp-server,
[e2fsprogs](https://e2fsprogs.sourceforge.net), [Avahi](https://avahi.org), Android's
adbd with [Buildroot](https://buildroot.org)'s patches, and the font
[Lexend](https://github.com/googlefonts/lexend).

The code in this repository is under the [MIT licence](LICENSE), except the patches:
those in `kernel/` and `uboot/` are GPL-2.0, like what they change, and those in
`src/adbd-patches` have the licence of Buildroot and Android.

The image has parts with other terms, among them ARM's Mali driver and Rockchip's
loader, which are not open source. Their licences are in
[`assets/licenses`](assets/licenses), and in the system in `/usr/share/licenses` and
`/usr/share/doc`. dArkOS notes that it includes components for non-commercial use
only, so do not sell the image or cards with it. The exact source of every open part,
with its version or commit, is in `build/`.

Bass OS is not made or supported by Powkiddy.
