#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Static and real-systemctl preset guard for mobile broadband.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
preset_rel="usr/lib/systemd/system-preset"
base_presets="$root/mkosi.images/base/mkosi.extra/$preset_rel"
snow_presets="$root/shared/snow/tree/$preset_rel"
floe_presets="$root/shared/floe/tree/$preset_rel"

PASS=0
FAIL=0
pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

make_root() { # dir preset_dirs...
    local dir="$1" units="$1/usr/lib/systemd/system" src
    shift
    mkdir -p "$units" "$dir/$preset_rel" "$dir/etc"
    cat >"$units/ModemManager.service" <<'EOF'
[Unit]
Description=Modem Manager

[Service]
ExecStart=/bin/true

[Install]
WantedBy=multi-user.target
Alias=dbus-org.freedesktop.ModemManager1.service
EOF
    echo 'enable *' >"$dir/$preset_rel/99-default.preset"
    for src in "$@"; do
        cp "$src"/*.preset "$dir/$preset_rel/"
    done
    systemctl --root="$dir" preset-all >/dev/null 2>&1
}

link_enabled() { [[ -L "$1" ]]; }

if grep -Fxq 'enable ModemManager.service' "$snow_presets/03-core.preset"; then
    pass 'Snow preset enables ModemManager.service'
else
    fail 'Snow preset must enable ModemManager.service'
fi

for file in "$base_presets/03-core.preset" "$floe_presets/03-core.preset"; do
    if grep -Fxq 'disable ModemManager.service' "$file"; then
        pass "$(realpath --relative-to="$root" "$file") keeps ModemManager disabled"
    else
        fail "$(realpath --relative-to="$root" "$file") must keep ModemManager disabled"
    fi
done

for profile in snow snowfield; do
    if grep -Fxq 'Include=%D/shared/composition/snow/mkosi.conf' "$root/mkosi.profiles/$profile/mkosi.conf"; then
        pass "$profile uses the shared Snow composition"
    else
        fail "$profile must use the shared Snow composition"
    fi
done

if grep -Fxq 'ExtraTrees=%D/shared/snow/tree' "$root/shared/composition/snow/mkosi.conf" &&
   grep -Fxq 'Include=%D/shared/composition/snow/mkosi.conf' "$root/mkosi.profiles/snow/mkosi.conf"; then
    pass 'shared/snow/tree is delivered by the Snow composition'
else
    fail 'shared/snow/tree must remain in the Snow composition'
fi

if grep -Fxq 'ExtraTrees=%D/shared/floe/tree' "$root/shared/composition/floe/mkosi.conf" &&
   grep -Fxq 'ExtraTrees=%D/shared/floe/tree' "$root/shared/composition/sundog/mkosi.conf"; then
    pass 'Floe and Sundog keep the Floe preset tree'
else
    fail 'Floe and Sundog must keep the Floe preset tree'
fi

if grep -Fxq '         mobile-broadband-provider-info' "$root/shared/packages/snow/mkosi.conf" &&
   grep -Fxq '         modemmanager' "$root/shared/packages/snow/mkosi.conf"; then
    pass 'Snow packages include mobile-broadband-provider-info and modemmanager'
else
    fail 'Snow package list must retain both mobile-broadband packages'
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

make_root "$work/base" "$base_presets"
if [[ $(systemctl --root="$work/base" is-enabled ModemManager.service 2>/dev/null || true) == disabled ]]; then
    pass 'base preset composition leaves ModemManager disabled'
else
    fail 'base preset composition must leave ModemManager disabled'
fi

make_root "$work/floe" "$base_presets" "$floe_presets"
if [[ $(systemctl --root="$work/floe" is-enabled ModemManager.service 2>/dev/null || true) == disabled ]]; then
    pass 'Floe/Sundog preset composition leaves ModemManager disabled'
else
    fail 'Floe/Sundog preset composition must leave ModemManager disabled'
fi

make_root "$work/snow" "$base_presets" "$snow_presets"
if [[ $(systemctl --root="$work/snow" is-enabled ModemManager.service 2>/dev/null || true) == enabled ]] &&
   link_enabled "$work/snow/etc/systemd/system/multi-user.target.wants/ModemManager.service" &&
   link_enabled "$work/snow/etc/systemd/system/dbus-org.freedesktop.ModemManager1.service"; then
    pass 'Snow preset enables ModemManager and recreates its D-Bus alias'
else
    fail 'Snow preset must enable ModemManager and recreate its D-Bus alias'
fi

manifest="$work/snow/usr/share/snosi/enablement-manifest.txt"
mkdir -p "${manifest%/*}"
{
    find "$work/snow/etc/systemd/system" -mindepth 2 -maxdepth 2 \
        \( -path '*.wants/*' -o -path '*.requires/*' \) -type l -printf 'system %P\n'
    find "$work/snow/etc/systemd/system" -mindepth 1 -maxdepth 1 -type l \
        \( -lname '/usr/lib/systemd/*' -o -lname '/lib/systemd/*' \) -printf 'system %P\n'
} | LC_ALL=C sort >"$manifest"
if grep -Fxq 'system multi-user.target.wants/ModemManager.service' "$manifest" &&
   grep -Fxq 'system dbus-org.freedesktop.ModemManager1.service' "$manifest"; then
    pass 'enablement manifest records ModemManager and its D-Bus alias'
else
    fail 'enablement manifest must record ModemManager and its D-Bus alias'
fi

make_root "$work/masked" "$base_presets" "$snow_presets"
systemctl --root="$work/masked" mask ModemManager.service >/dev/null 2>&1
systemctl --root="$work/masked" preset-all >/dev/null 2>&1
if [[ $(systemctl --root="$work/masked" is-enabled ModemManager.service 2>/dev/null || true) == masked ]]; then
    pass 'mask on ModemManager wins over the Snow preset'
else
    fail 'mask on ModemManager must survive the Snow preset'
fi

printf '\n# Results: %d passed, %d failed\n' "$PASS" "$FAIL"
((FAIL == 0))
