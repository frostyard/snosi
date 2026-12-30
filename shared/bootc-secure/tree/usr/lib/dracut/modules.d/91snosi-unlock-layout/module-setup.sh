#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck disable=SC2154 # dracut inputs
check() { return 255; }
depends() { echo systemd; }
installkernel() { instmods vfat; }
install() {
    local id label dest=/usr/lib/snosi/unlock-keyboard
    inst_multiple /bin/sh od tr cat mktemp rmdir mount umount timeout udevadm loadkeys mkdir mv || return 1
    inst_script "$moddir/select" "$dest/select" || return 1
    inst_simple "$moddir/layouts" "$dest/layouts" || return 1
    while IFS='|' read -r id label; do
        # Build-time only: the ESP cannot supply a map, variant or option.
        ckbcomp -compact -model pc105 "$id" >"$initdir$dest/$id.kmap" || return 1
        [[ -s "$initdir$dest/$id.kmap" && -n $label ]] || return 1
    done <"$moddir/layouts"
    # Keep dracut's build-time console-setup output (covered by the /var
    # audit), but mask both suites' udev hooks inside the initrd so late
    # console events cannot reset the selected map. Leave real-root udev alone.
    mkdir -p "$initdir/etc/udev/rules.d" || return 1
    ln -sfn /dev/null "$initdir/etc/udev/rules.d/10-console.rules" || return 1
    ln -sfn /dev/null "$initdir/etc/udev/rules.d/90-console.rules" || return 1
    inst_simple "$moddir/snosi-unlock-layout.service" "$systemdsystemunitdir/snosi-unlock-layout.service" || return 1
    inst_simple "$moddir/console.conf" "$systemdsystemunitdir/systemd-ask-password-console.service.d/60-snosi-unlock-layout.conf" || return 1
    inst_simple "$moddir/plymouth.conf" "$systemdsystemunitdir/plymouth-start.service.d/60-snosi-unlock-layout.conf"
}
