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

installer="$root/shared/firn-installer"
profile="$root/mkosi.profiles/firn-installer"
conf="$installer/mkosi.conf"
# Keep the profile's package lists in the two known files. Do not let
# local mkosi drop-ins silently add another version of a pinned package.
local_conf_dirs=$(find "$profile" "$installer" -name mkosi.conf.d -print)
if [[ -n $local_conf_dirs ]]; then
    printf 'Firn ISO must not have profile-local mkosi.conf.d paths:\n%s\n' "$local_conf_dirs" >&2
    exit 1
fi

# Tokenize package selectors, including comma lists and continuations. Do
# not allow competing pins, even in a different list or with a qualifier.
selectors=$(sed -E '/^[[:blank:]]*[#;]/d; s/#.*//; s/^[[:blank:]]*(Packages|VolatilePackages)[[:blank:]]*=//' \
    "$root/mkosi.conf" "$profile/mkosi.conf" "$conf" | tr '[:blank:],"\047' '\n')
for pkg in frostyard-firn frostyard-firn-gui; do
    if ! grep -Fxq "Packages=$pkg=0.15.1" "$conf" ||
        [[ $(grep -E "^$pkg([=:/]|$)" <<< "$selectors") != "$pkg=0.15.1" ]]; then
        echo "Firn ISO must request exactly one selector for $pkg: $pkg=0.15.1" >&2
        exit 1
    fi
done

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

# The live ISO can inspect and release confirmed LVM groups, never auto-activate
# them or assemble MD arrays. The postinst also checks the installed payload.
lvm_conf="$root/shared/firn-installer/tree/etc/lvm/lvmlocal.conf"
grep -Fxq 'Packages=lvm2' "$conf" || {
    echo 'Firn ISO must ship lvm2 for existing volume groups' >&2
    exit 1
}
# Keep this override small and literal: an extra assignment or stanza can
# change the effective policy. The postinst also asks lvmconfig directly.
if ! diff -u - <(sed -E 's/#.*//; s/^[[:blank:]]+//; s/[[:blank:]]+$//; /^$/d' "$lvm_conf") <<'EOF'
global {
event_activation = 0
}
activation {
auto_activation_volume_list = []
}
EOF
then
    echo 'Firn ISO must ship only the LVM settings that disable automatic activation' >&2
    exit 1
fi
if [[ $(readlink "$root/shared/firn-installer/tree/etc/systemd/system/blk-availability.service") != /dev/null ]]; then
    echo 'Firn ISO must mask blk-availability.service to prevent shutdown deactivation' >&2
    exit 1
fi
if grep -Eq '^mdadm([=:/]|$)' <<< "$selectors"; then
    echo 'Firn ISO must not install mdadm' >&2
    exit 1
fi

# Keep the existing GTK 3 and GTK 4 payload (#1471). The postinst checks
# both toolkits' sonames.
for pkg in libgtk-3-0t64 libgtk-4-1; do
    grep -qE "^(Packages=|[[:space:]]+)$pkg([[:space:]=/]|$)" "$conf" || {
        echo "Firn ISO must keep $pkg in the GTK payload" >&2
        exit 1
    }
done
for so in libgtk-3.so.0 libgtk-4.so.1; do
    grep -Fq "$so" "$root/shared/firn-installer/postinst/mkosi.postinst.chroot" || {
        echo "Firn ISO postinst must check $so" >&2
        exit 1
    }
done

# GRUB offers both frontends plus opt-in speech; ordinary graphical is first and default.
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
if [[ $(awk '/^menuentry / {print; exit}' <<<"$grub") != *' --id=graphical --hotkey=g {' ]] ||
    ! grep -qx 'set default=graphical' <<<"$grub" ||
    ! grep -qx 'set timeout=5' <<<"$grub" ||
    ! grep -qx 'set timeout_style=menu' <<<"$grub"; then
    echo 'Firn ISO grub.cfg must show the graphical entry first and default to it after 5 seconds' >&2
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

# Keep intermediate failures within the kiosk. A clean exit can mean
# Quit or completion, and an ordinary nonzero exit must retain its retry.
for unit in firn-kiosk.service firn-kiosk-serial@.service; do
    instance=tty1
    [[ $unit != firn-kiosk-serial@.service ]] || instance='%i'
    stopped="firn-kiosk-stopped@$instance.service"
    for line in "OnSuccess=$stopped" "OnFailure=$stopped" \
        StartLimitIntervalSec=60 StartLimitBurst=3 Restart=on-failure RestartMode=direct RestartSec=2; do
        key=${line%%=*}
        if [[ $(grep -E "^[[:space:]]*${key}[[:space:]]*=" "$units/$unit") != "$line" ]]; then
            echo "$unit must set $line exactly once" >&2
            exit 1
        fi
    done
    if grep -Eq '^[[:space:]]*(SuccessExitStatus|RestartPreventExitStatus|RestartForceExitStatus)[[:space:]]*=' "$units/$unit"; then
        echo "$unit must not override the default exit-status handling" >&2
        exit 1
    fi
done
if ! grep -Fxq 'RestartMode=direct' "$units/firn-gui.service"; then
    echo 'firn-gui.service must defer handover until its retries are exhausted' >&2
    exit 1
fi

# The kiosk has already released the terminal (and may have wiped tty1)
# by the time this separate service writes the neutral instruction.
message_unit="$units/firn-kiosk-stopped@.service"
for line in 'TTYPath=/dev/%I' 'StandardOutput=tty' 'TTYVTDisallocate=no' \
    "ExecStart=/usr/bin/printf '%%s\n' 'Restart the computer to continue.'"; do
    grep -Fxq "$line" "$message_unit" || {
        echo "Console restart instructions must use $line" >&2
        exit 1
    }
done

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

# Reject extra [Service] sections and drop-ins rather than trying to
# merge them. A later block or drop-in can overwrite the llvmpipe setting.
if [[ $(grep -cE '^[[:space:]]*\[Service\][[:space:]]*$' "$gui_unit") != 1 ]]; then
    echo 'firn-gui.service must have exactly one [Service] section' >&2
    exit 1
fi
gui_dropins=$(find "$installer/tree" "$profile" \( \
    -name firn-gui.service.d -o -name firn-.service.d -o -name service.d \) -print)
if [[ -n $gui_dropins ]]; then
    printf 'Firn ISO must not have drop-ins for firn-gui.service:\n%s\n' "$gui_dropins" >&2
    exit 1
fi

# Within the one section, forbid reassignment, resets, environment files
# and unsets rather than emulating systemd's environment rules.
service=$(sed -n '/^\[Service\]$/,/^\[/{ /^[[:blank:]]*[#;]/!p; }' "$gui_unit")
if [[ $(grep -F 'LP_NUM_THREADS' <<< "$service") != 'Environment=LP_NUM_THREADS=0' ]] ||
    grep -Eq '^[[:blank:]]*(EnvironmentFile|UnsetEnvironment)[[:blank:]]*=|^[[:blank:]]*Environment[[:blank:]]*=[[:blank:]]*(\\)?$' <<< "$service"; then
    echo 'firn-gui.service must set only Environment=LP_NUM_THREADS=0 for llvmpipe without overrides' >&2
    exit 1
fi

grep -Fqx 'exec /usr/bin/python3 /usr/lib/firn/firn-gui-keyboard.py /usr/bin/cage -d -s -- /usr/bin/firn-gui --kiosk' \
    "$root/shared/firn-installer/tree/usr/lib/firn/firn-gui-session" || {
    echo 'Firn ISO graphical session must run firn-gui --kiosk under cage' >&2
    exit 1
}

# The graphical speech path needs the live packages, a private session bus
# and Xwayland for keyboard events. Keep speech settings out of the
# service-wide environment, which is also used for ordinary boots.
speech_unit="$root/shared/firn-installer/tree/etc/systemd/system/speech-dispatcherd.service"
if [[ $(readlink "$speech_unit") != /dev/null ]]; then
    echo 'Firn ISO must keep the system Speech Dispatcher masked' >&2
    exit 1
fi
for pkg in dbus-daemon at-spi2-core libglib2.0-bin python3 orca xwayland speech-dispatcher \
    speech-dispatcher-espeak-ng pipewire pipewire-bin wireplumber alsa-ucm-conf firmware-sof-signed; do
    grep -qE "^(Packages=|[[:space:]]+)$pkg$" "$conf" || {
        echo "Firn ISO speech needs $pkg" >&2
        exit 1
    }
done
if ! grep -Fxq 'Environment=GDK_BACKEND=wayland' "$gui_unit" ||
    grep -Eq '^Environment=.*(NO_AT_BRIDGE|FIRN_SCREEN_READER)=' "$gui_unit"; then
    echo 'Firn ISO must default to Wayland and keep speech settings in the speech launcher' >&2
    exit 1
fi
if ! grep -Fxq DisableAutoSpawn "$root/shared/firn-installer/tree/etc/speech-dispatcher/clients/90-firn.conf"; then
    echo 'Firn ISO must use only the session-owned Speech Dispatcher' >&2
    exit 1
fi
python3 "$root/test/firn-installer-session-test.py"
if ! grep -Eq '^(Packages=|[[:space:]]+)console-setup$' "$conf"; then
    echo 'Firn Wi-Fi needs ckbcomp from console-setup on the installer ISO' >&2
    exit 1
fi
python3 "$root/test/firn-wifi-test.py"

# Keep the living test contract aligned with the pinned kiosk integration.
for claim in 'Packages=frostyard-firn=0.15.1' \
    'Packages=frostyard-firn-gui=0.15.1' "runs \`firn-gui --kiosk\` under cage" \
    'Environment=LP_NUM_THREADS=0'; do
    grep -Fq "$claim" "$root/docs/design/testing.md" || {
        echo "docs/design/testing.md must document the Firn ISO contract: $claim" >&2
        exit 1
    }
done

echo 'Firn ISO static sandbox and boot-entry contract passed'
