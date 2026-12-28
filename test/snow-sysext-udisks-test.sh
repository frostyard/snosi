#!/usr/bin/env bash
# Run with udevadm and bubblewrap. No real device or running udev daemon is needed.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
rule="$repo/shared/snow/tree/usr/lib/udev/rules.d/99-snosi-sysext-udisks.rules"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

sys="$tmp/sys"
loop=/devices/virtual/block/loop42
part="$loop/loop42p1"
mkdir -p "$sys/class/block" "$sys$loop/loop" "$sys$part" "$tmp/rules"
cp "$rule" "$tmp/rules/"
ln -s /sys/class/block "$sys$loop/subsystem"
ln -s /sys/class/block "$sys$part/subsystem"
printf 'MAJOR=7\nMINOR=42\nDEVNAME=loop42\nDEVTYPE=disk\n' >"$sys$loop/uevent"
printf 'MAJOR=259\nMINOR=16\nDEVNAME=loop42p1\nDEVTYPE=partition\n' >"$sys$part/uevent"

check() {
    local backing=$1 device=$2 expected=$3 output
    printf '%s\n' "$backing" >"$sys$loop/loop/backing_file"
    output=$(bwrap --unshare-user --ro-bind / / --ro-bind "$sys" /sys \
        --dev /dev --tmpfs /run --tmpfs /etc/udev \
        --ro-bind "$tmp/rules" /usr/lib/udev/rules.d \
        --setenv SYSTEMD_DEVICE_VERIFY_SYSFS 0 udevadm test "/sys$device" 2>&1) || {
        printf '%s\n' "$output" >&2
        return 1
    }
    if ! grep -Eq "^[[:space:]]*DEVTYPE=(disk|partition)$" <<<"$output"; then
        printf 'No udev properties for %s:\n%s\n' "$device" "$output" >&2
        return 1
    fi
    if grep -Eq '^[[:space:]]*UDISKS_IGNORE=1$' <<<"$output"; then
        [[ $expected == hidden ]] && return 0
    else
        [[ $expected == visible ]] && return 0
    fi
    printf '%s backed by %s should be %s:\n%s\n' "$device" "$backing" "$expected" "$output" >&2
    return 1
}

for device in "$loop" "$part"; do
    check /var/lib/extensions.d/localsend_20261227_13_x86-64.raw "$device" hidden
    check /lib/extensions.d/localsend_20261227_13_x86-64.raw "$device" hidden
    check /home/user/disk.raw "$device" visible
    check /var/lib/extensions.d-backup/localsend.raw "$device" visible
done
printf 'PASS: udev hides managed sysext loops and partitions only\n'
