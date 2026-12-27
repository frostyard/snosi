#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# The base preset policy enables unattended staging, not unattended reboot.
# Use systemctl's offline install mode; no units run in this fixture.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
base="$repo/mkosi.images/base/mkosi.extra/usr/lib/systemd"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
units="$root/usr/lib/systemd/system"
presets="$root/usr/lib/systemd/system-preset"
mkdir -p "$units" "$presets" "$root/etc/systemd/system"

stage=bootc-update-stage.timer
upstream=bootc-fetch-apply-updates.timer
cp "$base/system/$stage" "$base/system/bootc-update-stage.service" "$units/"
printf '[Unit]\nDescription=Timers target\n' >"$units/timers.target"
# Stand-in for the timer supplied by the bootc package, not by this repo.
printf '[Timer]\nOnBootSec=1h\n[Install]\nWantedBy=timers.target\n' >"$units/$upstream"
printf 'enable *\n' >"$presets/99-default.preset"
cp "$base/system-preset/"*.preset "$presets/"

systemctl --root="$root" preset-all
expect_state() {
    local unit=$1 expected=$2 actual
    actual=$(systemctl --root="$root" is-enabled "$unit" || true)
    if [[ $actual != "$expected" ]]; then
        printf 'not ok - %s is %s, expected %s\n' "$unit" "${actual:-unknown}" "$expected" >&2
        return 1
    fi
}
expect_state "$stage" enabled
[[ -L "$root/etc/systemd/system/timers.target.wants/$stage" ]] || {
    echo "not ok - timers.target does not pull in $stage" >&2
    exit 1
}
expect_state "$upstream" disabled
printf 'ok - base presets enable %s and leave %s disabled\n' "$stage" "$upstream"
