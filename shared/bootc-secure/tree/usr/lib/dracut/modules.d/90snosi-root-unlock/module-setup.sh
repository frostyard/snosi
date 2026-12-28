#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck disable=SC2154 # $moddir and $systemdsystemunitdir come from dracut.

# Keep the prompt for the encrypted root until it is answered.
# systemd-gpt-auto-generator lifts the job timeout of /dev/mapper/root, but the
# initrd waits for /dev/gpt-auto-root, which keeps the 90 s default. The prompt
# also ends when systemd-cryptsetup runs out of attempts. Both end in emergency
# mode, where the root account is locked.

check() {
    return 255
}

depends() {
    echo systemd
}

install() {
    inst_simple "$moddir/device.conf" \
        "$systemdsystemunitdir/dev-gpt\\x2dauto\\x2droot.device.d/50-snosi-root-unlock.conf"
    inst_simple "$moddir/cryptsetup.conf" \
        "$systemdsystemunitdir/systemd-cryptsetup@root.service.d/50-snosi-root-unlock.conf"
}
