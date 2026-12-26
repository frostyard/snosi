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
if [ -n "${FAIL_PRESET:-}" ] && [ "$*" = "--preset-mode=enable-only preset -- $FAIL_PRESET" ]; then
    echo "injected preset failure for $FAIL_PRESET" >&2
    exit 1
fi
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
    printf 'enable *.service\nenable *.timer\n' > "$vendor/$scope-preset/10-test.preset"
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

# Legacy state protects names in either source, including a unit whose
# WantedBy= changed and one returning from the last removal report. A
# long-absent unit missing from both sources is indistinguishable from a
# genuinely new unit, so both receive the preset on this one transition.
setup legacy system
unit disabled.service default.target
unit reappearing.service default.target
ctl preset disabled.service reappearing.service
ctl disable disabled.service reappearing.service
printf 'system default.target.wants/disabled.service\n' > "$state_dir/enablement-manifest.applied"
printf 'system default.target.wants/%s.service\n' removed removed-later > "$state_dir/preset-removals"
unit disabled.service other.target
unit removed.service default.target
unit newly-masked.service default.target
ctl mask newly-masked.service
printf '[Timer]\nOnBootSec=5min\n[Install]\nWantedBy=default.target\n' > "$vendor/$scope/updex-update.timer"
write_manifest other.target.wants/disabled.service default.target.wants/{newly-masked.service,reappearing.service,removed.service,updex-update.timer}
run
expect_state disabled.service disabled
expect_state removed.service disabled
expect_state newly-masked.service masked
expect_state reappearing.service enabled
expect_state updex-update.timer enabled

ctl disable updex-update.timer
unit removed-later.service default.target
unit new.service default.target
write_manifest other.target.wants/disabled.service default.target.wants/{new.service,reappearing.service,removed.service,removed-later.service,updex-update.timer}
run
expect_state disabled.service disabled
expect_state removed-later.service disabled
expect_state updex-update.timer disabled
expect_state new.service enabled

# A failed preset must not advance the snapshot or history, including on
# the first upgrade. The real preset creates the alias on retry; an alias
# entry can sort before its unit and is not itself a preset target.
setup retry system
unit unchanged.service default.target
printf 'system default.target.wants/unchanged.service\n' > "$state_dir/enablement-manifest.applied"
cp "$state_dir/enablement-manifest.applied" "$root/old-snapshot"
unit retry.service default.target
printf 'Alias=alias.service\n' >> "$vendor/$scope/retry.service"
write_manifest alias.service default.target.wants/{retry,unchanged}.service
if FAIL_PRESET=retry.service run; then
    echo "not ok - $scenario/$scope: preset failure did not fail reconciliation" >&2
    rc=1
fi
if [[ -e "$state_dir/enablement-units.seen" ]] || ! cmp -s "$root/old-snapshot" "$state_dir/enablement-manifest.applied"; then
    echo "not ok - $scenario/$scope: state advanced after a failed preset" >&2
    rc=1
fi
expect_state retry.service disabled
run
expect_state retry.service enabled
expect_state alias.service alias
if [[ ! -f "$state_dir/enablement-units.seen" ]] || ! cmp -s "$manifest" "$state_dir/enablement-manifest.applied"; then
    echo "not ok - $scenario/$scope: state did not advance after retry" >&2
    rc=1
fi
exit "$rc"
