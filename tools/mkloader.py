#!/usr/bin/env python3
"""Put our U-Boot in dArkOS's loader package, next to its trusted firmware.

    mkloader.py STOCK UBOOT DTB OUT

The result is read back the way the SPL does it: every part where the header
says, with its SHA-256.
"""
import hashlib
import os
import subprocess
import sys
import tempfile

SIZE = 2 << 20
# Where the SPL puts each part.
LOAD = {'uboot': 0xa00000, 'atf-1': 0x40000, 'atf-2': 0xfdcc1000, 'atf-3': 0x6a000,
        'atf-4': 0xfdcd0000, 'atf-5': 0xfdcce000, 'atf-6': 0x68000, 'fdt': None}


def get(path, part, prop, *how):
    r = subprocess.run(['fdtget', *how, path, '/images/' + part, prop], capture_output=True, text=True)
    if r.returncode:
        sys.exit(f'{path}: no {prop} of {part}')
    return r.stdout.split()


def parts(path):
    with open(path, 'rb') as f:
        data = f.read()
    out = {}
    for n, load in LOAD.items():
        at, size = int(get(path, n, 'data-position')[0]), int(get(path, n, 'data-size')[0])
        want = ''.join(w.zfill(8) for w in get(path, n + '/hash', 'value', '-t', 'x'))
        out[n] = data[at:at + size]
        if at % 512 or len(out[n]) != size or hashlib.sha256(out[n]).hexdigest() != want:
            sys.exit(f'{path}: {n} is not what its header says')
        if load is not None and int(get(path, n, 'load', '-t', 'x')[0], 16) != load:
            sys.exit(f'{path}: {n} loads somewhere else')
    return out


def main(stock, uboot, dtb, dst):
    want = parts(stock)
    for n, path in ('uboot', uboot), ('fdt', dtb):
        with open(path, 'rb') as f:
            want[n] = f.read()
    its = '/dts-v1/;\n/ { description = "FIT Image with ATF/OP-TEE/U-Boot/MCU"; #address-cells = <1>; images {\n'
    with tempfile.TemporaryDirectory() as d:
        for n, b in want.items():
            with open(f'{d}/{n}.bin', 'wb') as f:
                f.write(b)
            kind = ('type = "standalone"; os = "U-Boot";' if n == 'uboot' else 'type = "flat_dt";' if n == 'fdt'
                    else 'type = "firmware"; os = "arm-trusted-firmware";')
            load = '' if LOAD[n] is None else f'load = <{LOAD[n]:#x}>;'
            its += (f'{n} {{ description = "{n}"; data = /incbin/("{n}.bin"); {kind} arch = "arm64"; '
                    f'compression = "none"; {load} hash {{ algo = "sha256"; }}; }};\n')
        its += ('}; configurations { default = "conf"; conf { description = "rk3568-evb"; rollback-index = <0>; '
                'firmware = "atf-1"; loadables = "uboot", "atf-2", "atf-3", "atf-4", "atf-5", "atf-6"; fdt = "fdt"; }; }; };\n')
        with open(f'{d}/u.its', 'w') as f:
            f.write(its)
        r = subprocess.run(['mkimage', '-f', 'u.its', '-E', '-p', '0xe00', '-B', '0x200', 'out'],
                           cwd=d, capture_output=True, text=True)
        if r.returncode:
            sys.exit(r.stdout + r.stderr)
        with open(f'{d}/out', 'rb') as f:
            fit = f.read()
    if len(fit) > SIZE:
        sys.exit(f'{len(fit)} bytes do not fit in {SIZE}')
    with open(dst, 'wb') as f:
        f.write(fit.ljust(SIZE, b'\0'))
    if parts(dst) != want:
        os.unlink(dst)
        sys.exit('it does not read back as it was written')
    print(f"loader OK: U-Boot {len(want['uboot'])} bytes, device tree {len(want['fdt'])}, dArkOS's trusted firmware")


main(*sys.argv[1:])
