#!/bin/sh
# devicetree.sh DTB: changes dArkOS's device tree for the RGB30 to ours.
set -eu
dtb=$1
fail() { echo "$dtb: $*" >&2; exit 1; }
get() { fdtget "$dtb" "$@"; }
put() { fdtput "$@"; }

# U-Boot adds these to the kernel's command line; dArkOS's has a root= of its own.
put -t s "$dtb" /chosen bootargs "earlycon=uart8250,mmio32,0xfe660000"

# The green LED stays off until a frontend turns it on.
[ "$(get /gpio-leds/led@1 label)" = battery_full ] || fail "no battery LED"
put -t s "$dtb" /gpio-leds/led@1 default-state off

# The SD card at SDR104, 65 MB/s instead of 22. The SoC follows the card to 1.8 V
# only once rockchip-iodomain has probed, and that waits for the PMIC. A supply
# that hangs off the PMIC as well makes the SD host probe after it.
sd=/dwmmc@fe2b0000
late=/vcc-sd-late
phandle=0x3f0
pmic=/i2c@fdd40000/pmic@20/regulators/DCDC_REG4
[ "$(get "$pmic" regulator-name)" = vcc_3v3 ] || fail "no vcc_3v3"
get "$sd" sd-uhs-sdr104 >/dev/null || fail "no SDR104"
! get "$sd" vmmc-supply >/dev/null 2>&1 || fail "the SD host has a supply already"
! dtc -I dtb -O dts "$dtb" 2>/dev/null | grep -q "phandle = <$phandle>;" || fail "phandle $phandle is taken"
supply=$(get -t x "$pmic" phandle)
put -c "$dtb" "$late"
put -t s "$dtb" "$late" compatible regulator-fixed
put -t s "$dtb" "$late" regulator-name vcc_sd_late
put -t u "$dtb" "$late" regulator-min-microvolt 3300000
put -t u "$dtb" "$late" regulator-max-microvolt 3300000
put -t x "$dtb" "$late" regulator-always-on
put -t x "$dtb" "$late" regulator-boot-on
put -t x "$dtb" "$late" vin-supply "0x$supply"
put -t x "$dtb" "$late" phandle "$phandle"
put -t x "$dtb" "$sd" vmmc-supply "$phandle"

# Linux would power each host up once for nothing, 40 ms apiece.
for host in dwmmc@fe000000 dwmmc@fe2b0000 dwmmc@fe2c0000; do
	get "/$host" compatible >/dev/null || fail "no $host"
	put -t x "$dtb" "/$host" no-prescan-powerup
done
