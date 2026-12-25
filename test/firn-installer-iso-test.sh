#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Static Firn installer ISO sandbox and boot-entry contract. The old QEMU
# harness installed retired A/B products; it is not evidence for secure bootc
# installation.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ ${1:-} != --static || $# -ne 1 ]]; then
    echo "BLOCKED: the former Firn ISO live harness installed retired A/B products. Secure bootc fresh-install proof belongs to Firn's lab matrix (core ADR-0031); run this script with --static for the ISO sandbox check." >&2
    exit 2
fi

grep -Fqx 'SandboxTrees=%D/shared/bootc-secure/package-manager' \
    "$root/shared/firn-installer/mkosi.conf" || {
    echo 'Firn ISO must use the bootc Forky sandbox' >&2
    exit 1
}

conf="$root/shared/firn-installer/mkosi.conf"
pinned=$(grep -Fxc 'Packages=frostyard-firn=0.13.3' "$conf" || true)
any=$(grep -cE '^(Packages=|[[:space:]]+)frostyard-firn([[:space:]=/]|$)' "$conf" || true)
if [[ $pinned -ne 1 || $any -ne 1 ]]; then
    echo 'Firn ISO must install exactly one Packages=frostyard-firn=0.13.3' >&2
    exit 1
fi

# ADR-0019: every download shares the ISO's bytes, so the build's SSH host
# keys must not ship (test/no-private-keys-test.sh checks that the profile
# runs the guard). Keys come from sshd-keygen on each boot, keyed on the
# missing ed25519 key rather than on first-boot detection.
grep -Fqx 'rm -f /etc/ssh/ssh_host_*' \
    "$root/shared/firn-installer/postinst/mkosi.postinst.chroot" || {
    echo 'Firn ISO postinst must remove the build-time SSH host keys' >&2
    exit 1
}
dropin=usr/lib/systemd/system/sshd-keygen.service.d/10-run-when-keys-missing.conf
grep -Fqx "ExtraTrees=%D/mkosi.images/base/mkosi.extra/$dropin:/$dropin" "$conf" || {
    echo 'Firn ISO must ship the sshd-keygen drop-in that generates missing host keys' >&2
    exit 1
}

# Firn reads each image's org.frostyard.core-flatpaks label (firn
# ADR-0018); the retired ISO fallback gave every product Snow's set.
fallback=usr/share/firn/core-flatpaks.json
# grep -F >/dev/null, not -q: -q exits on the first match and, under
# pipefail, the upstream grep's SIGPIPE would make the match look false.
if grep -v '^[[:space:]]*#' "$conf" "$root/Justfile" | grep -F "$fallback" >/dev/null ||
    [[ -e "$root/shared/firn-installer/tree/$fallback" ]]; then
    echo "Firn ISO must not ship the retired /$fallback fallback" >&2
    exit 1
fi

# Both firn wizards offer ext4, btrfs and xfs roots for every image, on a
# FAT ESP; each needs the package with its mkfs tools (#1158: no xfsprogs,
# so every XFS install failed preflight). The postinst checks the binaries.
for choice in ext4:e2fsprogs btrfs:btrfs-progs xfs:xfsprogs esp:dosfstools; do
    pkg=${choice#*:}
    grep -qE "^(Packages=|[[:space:]]+)$pkg([[:space:]=/]|$)" "$conf" || {
        echo "Firn ISO must install $pkg for firn's ${choice%%:*} filesystem" >&2
        exit 1
    }
done
grep -Fqx 'for tool in mkfs.fat mkfs.ext4 mkfs.btrfs btrfs mkfs.xfs; do' \
    "$root/shared/firn-installer/postinst/mkosi.postinst.chroot" || {
    echo 'Firn ISO postinst must check every mkfs tool firn uses' >&2
    exit 1
}

# Both GUI toolkits stay until the firn-gui pin moves to the MyGo 1.0 release
# (#1471): GTK 3 for the pinned 0.13.3 GUI, GTK 4 for the MyGo 1.0 GUI. The
# postinst checks both toolkits' sonames.
for pkg in libgtk-3-0t64 libgtk-4-1; do
    grep -qE "^(Packages=|[[:space:]]+)$pkg([[:space:]=/]|$)" "$conf" || {
        echo "Firn ISO must install $pkg while its firn-gui pin needs both GTK toolkits" >&2
        exit 1
    }
done
for so in libgtk-3.so.0 libgtk-4.so.1; do
    grep -Fq "$so" "$root/shared/firn-installer/postinst/mkosi.postinst.chroot" || {
        echo "Firn ISO postinst must check $so" >&2
        exit 1
    }
done

# The graphical entry's frontend pins the same release as frostyard-firn
# (docs/adr/0022-installer-graphical-and-console-boot-entries.md).
gui_pinned=$(grep -Fxc 'Packages=frostyard-firn-gui=0.13.3' "$conf" || true)
gui_any=$(grep -cE '^(Packages=|[[:space:]]+)frostyard-firn-gui([[:space:]=/]|$)' "$conf" || true)
if [[ $gui_pinned -ne 1 || $gui_any -ne 1 ]]; then
    echo 'Firn ISO must install exactly one Packages=frostyard-firn-gui=0.13.3' >&2
    exit 1
fi

# GRUB offers both frontends plus opt-in speech; console stays the default.
# The two graphical entries differ only in the explicit speech argument.
grub=$(sed -n "/^cat >\"\$WORK\/grub.cfg\" <<'EOF'\$/,/^EOF\$/p" \
    "$root/shared/firn-installer/tools/build-iso.sh")
entry_args() { # entry title -> its linux line, minus the target selector
    awk -v t="menuentry \"$1\"" 'index($0, t) == 1 {e = 1; next}
        e && /^}/ {exit} e && $1 == "linux" {print}' <<<"$grub"
}
graphical=$(entry_args 'Install snosi (graphical)')
console=$(entry_args 'Install snosi (console)')
speech=$(entry_args 'Install snosi (graphical with speech)')
if [[ $(grep -c '^menuentry ' <<<"$grub") -ne 3 ||
    $graphical != *' systemd.unit=firn-graphical.target' ||
    $console != *' systemd.unit=firn-console.target' ||
    ${graphical% systemd.unit=*} != "${console% systemd.unit=*}" ||
    $speech != "$graphical firn.speech=1" ]]; then
    echo 'Firn ISO grub.cfg must preserve both frontends and add opt-in graphical speech' >&2
    exit 1
fi
for entry in '"Install snosi (graphical)" --id=graphical --hotkey=g' \
    '"Install snosi (console)" --id=console --hotkey=t' \
    '"Install snosi (graphical with speech)" --id=speech --hotkey=s'; do
    grep -Fqx "menuentry $entry {" <<<"$grub" || {
        echo "Firn ISO grub.cfg is missing boot entry $entry" >&2
        exit 1
    }
done
if ! grep -qx 'set default=console' <<<"$grub" ||
    ! grep -qxE 'set timeout=[1-9][0-9]*' <<<"$grub"; then
    echo 'Firn ISO grub.cfg must show a timed menu that defaults to the console entry' >&2
    exit 1
fi

# All entries print the same loading message before GRUB reads the large
# initramfs, so a user sees progress on the display and on serial (snosi#1097).
entry_echo() { # entry title -> its echo lines, before its linux line
    awk -v t="menuentry \"$1\"" 'index($0, t) == 1 {e = 1; next}
        e && /^}/ {exit} e && $1 == "linux" {exit} e && $1 == "echo" {print}' <<<"$grub"
}
graphical_echo=$(entry_echo 'Install snosi (graphical)')
console_echo=$(entry_echo 'Install snosi (console)')
speech_echo=$(entry_echo 'Install snosi (graphical with speech)')
if [[ -z "$graphical_echo" || "$graphical_echo" != "$console_echo" ||
    "$graphical_echo" != "$speech_echo" ||
    $graphical_echo != *'Loading the snosi installer'* ]]; then
    echo 'Firn ISO grub.cfg entries must print the same loading message before linux (snosi#1097)' >&2
    exit 1
fi
# The signed monolithic GRUB carries no progress module and Secure Boot loads
# no module, so grub.cfg must insmod nothing and use no progress bar.
if grep -qwE 'insmod|progress' <<<"$grub"; then
    echo 'Firn ISO grub.cfg must not load modules: the signed GRUB has no progress module and Secure Boot loads none (snosi#1097)' >&2
    exit 1
fi

# Only firn-console.target starts the TUI on tty1 and only firn-graphical.target
# starts firn-gui; the serial TUI runs under both.
units="$root/shared/firn-installer/tree/usr/lib/systemd/system"
wants=$(cd "$units" && find . -path './*.wants/*' | sort)
for link in firn-console.target.wants/firn-kiosk.service \
    firn-graphical.target.wants/firn-gui.service \
    multi-user.target.wants/firn-kiosk-serial@ttyS0.service; do
    [[ -L "$units/$link" ]] || {
        echo "Firn ISO must enable $link" >&2
        exit 1
    }
done
if [[ $(grep -cE '/(firn-kiosk|firn-gui)\.service$' <<<"$wants") -ne 2 ]]; then
    echo 'Firn ISO must want the tty1 frontends only from their boot-entry targets' >&2
    exit 1
fi
grep -Fqx 'ln -sf /usr/lib/systemd/system/firn-console.target /etc/systemd/system/default.target' \
    "$root/shared/firn-installer/postinst/mkosi.postinst.chroot" || {
    echo 'Firn ISO default.target must be firn-console.target' >&2
    exit 1
}

# Retriable failures must not start the next tty1 owner. With systemd's
# default RestartMode, starting and stopping the TUI on each GUI crash can
# exhaust the TUI's own start limit before the final handoff.
for unit in firn-gui.service firn-kiosk.service; do
    if ! grep -Fxq 'RestartMode=direct' < <(sed -n '/^\[Service\]$/,/^\[/p' "$units/$unit"); then
        echo "$unit must defer OnFailure until its retries are exhausted" >&2
        exit 1
    fi
done

# A terminal TUI failure must leave a visible diagnostic, not a login prompt.
message_unit=firn-kiosk-unavailable.service
if ! grep -Fxq "OnFailure=$message_unit" "$units/firn-kiosk.service" ||
    grep -Fq 'OnFailure=getty@tty1.service' "$units/firn-kiosk.service" ||
    ! grep -Fxq 'TTYPath=/dev/tty1' "$units/$message_unit" ||
    ! grep -Fxq 'StandardOutput=tty' "$units/$message_unit" ||
    ! grep -Fxq 'ExecStartPre=-/usr/bin/chvt 1' "$units/$message_unit" ||
    ! grep -Fxq 'TTYVTDisallocate=no' "$units/$message_unit"; then
    echo 'Firn ISO must leave a visible error on tty1 when the TUI fails' >&2
    exit 1
fi
failure='The console installer failed to start or crashed.'
recovery='Use the serial installer on ttyS0, or reboot to retry.'
if ! grep -Fxq "ExecStart=/usr/bin/printf '%%s\n' '$failure' '$recovery'" \
    < <(sed -n '/^\[Service\]$/,/^\[/p' "$units/$message_unit"); then
    echo "$message_unit must print the failure and recovery instructions" >&2
    exit 1
fi

# firn-gui.service hands tty1 to the TUI on every exit path. It must carry no
# Condition*: Conflicts= stops getty before Conditions are evaluated.
gui_unit="$units/firn-gui.service"
for line in OnFailure=firn-kiosk.service OnSuccess=firn-kiosk.service \
    RestartPreventExitStatus=77 ExecStart=/usr/lib/firn/firn-gui-session; do
    grep -Fqx "$line" "$gui_unit" || {
        echo "firn-gui.service must set $line" >&2
        exit 1
    }
done
if grep -qE '^Condition' "$gui_unit" ||
    ! grep -qx '        exit 77' "$root/shared/firn-installer/tree/usr/lib/firn/firn-gui-session"; then
    echo 'firn-gui.service must not be conditional; firn-gui-session exits 77 without a display' >&2
    exit 1
fi

grep -Fqx 'exec /usr/bin/cage -d -s -- /usr/bin/firn-gui --kiosk' \
    "$root/shared/firn-installer/tree/usr/lib/firn/firn-gui-session" || {
    echo 'Firn ISO graphical session must run firn-gui --kiosk under cage' >&2
    exit 1
}

# The graphical speech path needs the live packages, a private session bus
# and Orca started where Cage has set WAYLAND_DISPLAY. Ordinary boots leave
# the bridge off; keep it out of the service-wide environment.
speech_unit="$root/shared/firn-installer/tree/etc/systemd/system/speech-dispatcherd.service"
if [[ $(readlink "$speech_unit") != /dev/null ]]; then
    echo 'Firn ISO must keep the system Speech Dispatcher masked' >&2
    exit 1
fi
for pkg in dbus-daemon at-spi2-core libglib2.0-bin python3 orca speech-dispatcher \
    speech-dispatcher-espeak-ng pipewire pipewire-bin wireplumber alsa-ucm-conf firmware-sof-signed; do
    grep -qE "^(Packages=|[[:space:]]+)$pkg$" "$conf" || {
        echo "Firn ISO speech needs $pkg" >&2
        exit 1
    }
done
if grep -q 'Environment=NO_AT_BRIDGE' "$gui_unit"; then
    echo 'Firn ISO must let the session launcher control the accessibility bridge' >&2
    exit 1
fi
if ! grep -Fxq DisableAutoSpawn "$root/shared/firn-installer/tree/etc/speech-dispatcher/clients/90-firn.conf"; then
    echo 'Firn ISO must use only the session-owned Speech Dispatcher' >&2
    exit 1
fi
python3 "$root/test/firn-installer-session-test.py"

# Keep the living test contract aligned with the pinned kiosk integration.
for claim in 'Packages=frostyard-firn=0.13.3' \
    'Packages=frostyard-firn-gui=0.13.3' "runs \`firn-gui --kiosk\` under cage"; do
    grep -Fq "$claim" "$root/docs/design/testing.md" || {
        echo "docs/design/testing.md must document the Firn ISO contract: $claim" >&2
        exit 1
    }
done

echo 'Firn ISO static sandbox and boot-entry contract passed'
