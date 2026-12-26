#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Exercise image policy changes against a real, unprivileged systemctl --root.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
reconcile="$repo/mkosi.images/base/mkosi.extra/usr/libexec/preset-reconcile"
real_systemctl=$(command -v systemctl)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
cat > "$work/bin/systemctl" <<'SH'
#!/bin/sh
exec "$REAL_SYSTEMCTL" --root="$TEST_ROOT" "$@"
SH
chmod +x "$work/bin/systemctl"

setup() {
    scenario=$1 scope=$2
    root="$work/$scenario-$scope"
    vendor="$root/usr/lib/systemd"
    manifest="$root/usr/share/snosi/enablement-manifest.txt"
    state_dir="$root/var/lib/snosi"
    mkdir -p "$vendor/$scope" "$vendor/$scope-preset" \
        "$root/etc/systemd/$scope" "${manifest%/*}" "$state_dir"
    touch "$root/var/lib/preset-enablement.done"
    printf 'enable *.service\n' > "$vendor/$scope-preset/10-test.preset"
    printf '[Unit]\nDescription=Test target\n' > "$vendor/$scope/default.target"
    cp "$vendor/$scope/default.target" "$vendor/$scope/other.target"
    # Run the shipped script with only its absolute data paths redirected.
    sed -e "s#=/usr/share/snosi#=$root/usr/share/snosi#" \
        -e "s#=/var/lib#=$root/var/lib#" "$reconcile" > "$root/reconcile"
    scope_args=()
    if [[ "$scope" == user ]]; then scope_args=(--global); fi
}

ctl() { "$real_systemctl" --root="$root" "${scope_args[@]}" "$@"; }
run() { REAL_SYSTEMCTL="$real_systemctl" TEST_ROOT="$root" PATH="$work/bin:$PATH" bash "$root/reconcile"; }
unit() {
    printf '[Service]\nExecStart=/bin/true\n[Install]\nWantedBy=%s\n' "$2" > "$vendor/$scope/$1"
}
write_manifest() {
    local link
    for link do printf '%s %s\n' "$scope" "$link"; done | LC_ALL=C sort > "$manifest"
}

rc=0
expect_state() {
    local actual
    actual=$(ctl is-enabled "$1" || true)
    if [[ "$actual" != "$2" ]]; then
        echo "not ok - $scenario/$scope: $1 is ${actual:-unknown}, expected $2" >&2
        rc=1
    else
        echo "ok - $scenario/$scope: $1 is $2"
    fi
}

for scope in system user; do
    for scenario in newlink retarget readd; do
        setup "$scenario" "$scope"
        for name in disabled masked unchanged; do
            unit "$name.service" default.target
        done
        write_manifest default.target.wants/{disabled,masked,unchanged}.service
        # Simulate first-boot presets, then the administrator's choices.
        ctl preset disabled.service masked.service unchanged.service
        run
        ctl disable disabled.service masked.service unchanged.service
        ctl mask masked.service
        expect_state disabled.service disabled
        expect_state masked.service masked

        if [[ "$scenario" == readd ]]; then
            rm "$vendor/$scope/disabled.service" "$vendor/$scope/masked.service"
            write_manifest default.target.wants/unchanged.service
            run
            # Advance a second image while the units are absent: the last
            # removal report alone is not enough to remember these names.
            unit intermediate.service default.target
            write_manifest default.target.wants/{intermediate,unchanged}.service
            run
        fi

        entries=(default.target.wants/{new,unchanged}.service)
        unit new.service default.target
        case "$scenario" in
            newlink)
                wanted_by='default.target other.target'
                entries+=(default.target.wants/{disabled,masked}.service other.target.wants/{disabled,masked}.service)
                ;;
            retarget)
                wanted_by=other.target
                entries+=(other.target.wants/{disabled,masked}.service)
                ;;
            readd)
                wanted_by=default.target
                entries+=(default.target.wants/{disabled,masked,intermediate}.service)
                ;;
        esac
        unit disabled.service "$wanted_by"
        unit masked.service "$wanted_by"
        write_manifest "${entries[@]}"
        run
        expect_state new.service enabled
        expect_state disabled.service disabled
        expect_state masked.service masked
        expect_state unchanged.service disabled
    done
done

# An old install has only the last manifest and, at most, the most recent
# removals. On migration, a name absent from both could be a previously
# disabled unit returning after several images; it must not be preset.
setup legacy system
unit disabled.service default.target
unit reappearing.service default.target
ctl preset disabled.service reappearing.service
ctl disable disabled.service reappearing.service
printf 'system default.target.wants/disabled.service\n' > "$state_dir/enablement-manifest.applied"
printf 'system default.target.wants/removed.service\n' > "$state_dir/preset-removals"
unit disabled.service other.target
write_manifest other.target.wants/disabled.service default.target.wants/reappearing.service
run
expect_state disabled.service disabled
expect_state reappearing.service disabled

unit removed.service default.target
unit new.service default.target
write_manifest other.target.wants/disabled.service default.target.wants/{new,reappearing,removed}.service
run
expect_state disabled.service disabled
expect_state reappearing.service disabled
expect_state removed.service disabled
expect_state new.service enabled
exit "$rc"
