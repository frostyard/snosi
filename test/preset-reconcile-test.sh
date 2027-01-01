#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Exercise image policy changes against a real, unprivileged systemctl --root.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
reconcile="$repo/mkosi.images/base/mkosi.extra/usr/libexec/preset-reconcile"
drift_report="${reconcile%/*}/snosi-etc-drift-report"
real_systemctl=$(command -v systemctl)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
cat > "$work/bin/systemctl" <<'SH'
#!/bin/sh
if [ -n "${FAIL_PRESET:-}" ]; then
    case " $* " in
        *" preset -- $FAIL_PRESET ")
            echo "injected preset failure for $FAIL_PRESET" >&2
            exit 1
            ;;
    esac
fi
exec "$REAL_SYSTEMCTL" --root="$TEST_ROOT" "$@"
SH
chmod +x "$work/bin/systemctl"

setup() {
    scenario=$1 scope=$2
    root="$work/$scenario-$scope"
    vendor="$root/usr/lib/systemd"
    manifest="$root/usr/share/snosi/enablement-manifest.txt"
    state_dir="$root/etc/snosi/preset-reconcile"
    legacy_dir="$root/var/lib/snosi"
    mkdir -p "$root"
    # Deployments in a rollback fixture share one /var, not one /etc.
    if [[ -n "${3:-}" ]]; then ln -s "$3" "$root/var"; fi
    mkdir -p "$vendor/$scope" "$vendor/$scope-preset" \
        "$root/etc/systemd/$scope" "${manifest%/*}" "$state_dir" "$legacy_dir"
    touch "$root/var/lib/preset-enablement.done"
    printf 'enable *.service\nenable *.timer\n' > "$vendor/$scope-preset/10-test.preset"
    printf '[Unit]\nDescription=Test target\n' > "$vendor/$scope/default.target"
    cp "$vendor/$scope/default.target" "$vendor/$scope/other.target"
    # Run the shipped script with only its absolute data paths redirected.
    sed -e "s#=/usr/share/snosi#=$root/usr/share/snosi#" \
        -e "s#=/etc/snosi#=$root/etc/snosi#" \
        -e "s#=/var/lib#=$root/var/lib#" "$reconcile" > "$root/reconcile"
    scope_args=()
    if [[ "$scope" == user ]]; then scope_args=(--global); fi
}

ctl() { "$real_systemctl" --root="$root" "${scope_args[@]}" "$@"; }
run() { REAL_SYSTEMCTL="$real_systemctl" TEST_ROOT="$root" PATH="$work/bin:$PATH" bash "$root/reconcile"; }
report_removals() {
    # Use the real diff with scratch /etc trees. Enablement links carried
    # forward by bootc exist only in live /etc and are not M/D drift.
    mkdir -p "$root/pristine-etc"
    sed -e "s#^/usr/bin/snosi-etc-diff #\"$repo/mkosi.images/base/mkosi.extra/usr/bin/snosi-etc-diff\" #" \
        -e "s#=/etc/snosi#=$root/etc/snosi#" \
        -e "s#=/var/lib#=$root/var/lib#" "$drift_report" |
        SNOSI_ETC_DIFF_LIVE_ETC="$root/etc" SNOSI_ETC_DIFF_PRISTINE_ETC="$root/pristine-etc" bash
}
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

# Finalizing a new deployment merges the booted /etc, including local
# enablement links. Rollback just selects the older /etc without merging.
setup rollback-n system
n_root=$root
unit existing.service default.target
write_manifest default.target.wants/existing.service
ctl preset existing.service
run
ctl disable existing.service

setup rollback-n-plus-1 system "$n_root/var"
cp -a "$n_root/etc/." "$root/etc/"
unit existing.service default.target
unit new.service default.target
write_manifest default.target.wants/{existing,new}.service
run
expect_state new.service enabled
expect_state existing.service disabled

# Roll back to N and then upgrade from it, not from N+1. The shared /var
# has seen both boots, but N's /etc has neither a link nor history for new.
root=$n_root
run
setup rollback-n-plus-2 system "$n_root/var"
cp -a "$n_root/etc/." "$root/etc/"
unit existing.service default.target
unit new.service default.target
write_manifest default.target.wants/{existing,new}.service
run
expect_state new.service enabled
expect_state existing.service disabled

# On a forward upgrade the copied history must also carry an admin disable.
ctl disable new.service
n_plus_2_root=$root
setup rollback-n-plus-3 system "$n_root/var"
cp -a "$n_plus_2_root/etc/." "$root/etc/"
unit existing.service default.target
unit new.service other.target
write_manifest default.target.wants/existing.service other.target.wants/new.service
run
expect_state new.service disabled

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
printf 'system default.target.wants/disabled.service\n' > "$legacy_dir/enablement-manifest.applied"
printf 'system default.target.wants/%s.service\n' removed removed-later > "$legacy_dir/preset-removals"
unit disabled.service other.target
unit removed.service default.target
unit newly-masked.service default.target
ctl mask newly-masked.service
printf '[Timer]\nOnBootSec=5min\n[Install]\nWantedBy=default.target\n' > "$vendor/$scope/updex-update.timer"
write_manifest other.target.wants/disabled.service default.target.wants/{newly-masked.service,reappearing.service,removed.service,updex-update.timer}
run > "$root/boot.log"
cat "$root/boot.log"
if ! grep -Fxq 'skipping masked unit: system newly-masked.service' "$root/boot.log" ||
    grep -Fxq 'applying new enablement policy: system newly-masked.service' "$root/boot.log"; then
    echo "not ok - $scenario/$scope: a newly masked unit must be skipped" >&2
    rc=1
fi
if ! grep -Fxq 'system default.target.wants/disabled.service' "$legacy_dir/enablement-manifest.applied" ||
    ! grep -Fxq 'system default.target.wants/removed-later.service' "$legacy_dir/preset-removals" ||
    [[ -e "$legacy_dir/enablement-units.seen" ]]; then
    echo "not ok - $scenario/$scope: legacy /var files must not be written" >&2
    rc=1
fi
expect_state disabled.service disabled
expect_state removed.service disabled
expect_state newly-masked.service masked
expect_state reappearing.service enabled
expect_state updex-update.timer enabled
report_removals
if ! cmp -s "$legacy_dir/etc-drift.report" <(printf 'P\tsystem default.target.wants/disabled.service\n'); then
    echo "not ok - $scenario/$scope: drift report must use the deployment's removal list" >&2
    rc=1
fi

ctl disable updex-update.timer
unit removed-later.service default.target
unit new.service default.target
write_manifest other.target.wants/disabled.service default.target.wants/{new.service,newly-masked.service,reappearing.service,removed.service,removed-later.service,updex-update.timer}
run
expect_state disabled.service disabled
expect_state removed-later.service disabled
expect_state updex-update.timer disabled
expect_state new.service enabled
report_removals
if [[ -e "$legacy_dir/etc-drift.report" ]]; then
    echo "not ok - $scenario/$scope: no removals on this upgrade; ignore the stale /var list" >&2
    rc=1
fi

# An upgrade carries Bazaar's old global Wants link even though the new
# image no longer ships the unit. That retirement alone must not report drift.
setup retired-bazaar user
wants=graphical-session.target.wants
cp "$vendor/user/default.target" "$vendor/user/graphical-session.target"
unit bazaar.service graphical-session.target
unit other.service graphical-session.target
unit local.service graphical-session.target
write_manifest "$wants/bazaar.service" "$wants/other.service"
ctl preset bazaar.service other.service
ctl enable local.service
run
rm "$vendor/user/bazaar.service"
write_manifest "$wants/other.service"
run
report_removals
if [[ -e "$legacy_dir/etc-drift.report" || -e "$legacy_dir/etc-drift.hash" ]]; then
    echo "not ok - $scenario/$scope: retired Bazaar link must not report drift" >&2
    rc=1
else
    echo "ok - $scenario/$scope: retired Bazaar link did not report drift"
fi
expect_state local.service enabled

# An unrelated policy removal in the same target must still be reported.
: > "$manifest"
run
report_removals
if ! cmp -s "$legacy_dir/etc-drift.report" <(printf 'P\tuser %s/other.service\n' "$wants"); then
    echo "not ok - $scenario/$scope: drift report must keep other user policy removals" >&2
    rc=1
fi
expect_state other.service enabled
expect_state local.service enabled

# An image that starts to mask an enabled unit drops it from the manifest. The
# old link stays and does nothing, so it alone must not report drift.
setup masked-pcrlock system
wants=sysinit.target.wants
cp "$vendor/system/default.target" "$vendor/system/sysinit.target"
unit systemd-pcrlock-make-policy.service sysinit.target
unit other.service sysinit.target
write_manifest "$wants/other.service" "$wants/systemd-pcrlock-make-policy.service"
ctl preset systemd-pcrlock-make-policy.service other.service
run
ln -sf /dev/null "$vendor/system/systemd-pcrlock-make-policy.service"
write_manifest "$wants/other.service"
run
report_removals
if [[ -e "$legacy_dir/etc-drift.report" || -e "$legacy_dir/etc-drift.hash" ]]; then
    echo "not ok - $scenario/$scope: the masked pcrlock unit must not report drift" >&2
    rc=1
else
    echo "ok - $scenario/$scope: the masked pcrlock unit did not report drift"
fi

# Trixie Snow used to enable both keyring units. An upgrade preserves the
# old global wants links but masks both vendor units and drops their entries.
setup masked-keyring user
keyring_links=(graphical-session-pre.target.wants/gnome-keyring-daemon.service
               sockets.target.wants/gnome-keyring-daemon.socket)
other_link=graphical-session-pre.target.wants/other.service
for target in graphical-session-pre.target sockets.target; do
    cp "$vendor/user/default.target" "$vendor/user/$target"
done
unit gnome-keyring-daemon.service graphical-session-pre.target
printf 'Also=gnome-keyring-daemon.socket\n' >> "$vendor/user/gnome-keyring-daemon.service"
printf '[Socket]\nListenStream=%%t/keyring/control\n[Install]\nWantedBy=sockets.target\n' > "$vendor/user/gnome-keyring-daemon.socket"
unit other.service graphical-session-pre.target
write_manifest "${keyring_links[@]}" "$other_link"
ctl enable gnome-keyring-daemon.service other.service
run

BUILDROOT="$root" "$repo/shared/suite/trixie/gnome-keyring-mask.postinst"
write_manifest "$other_link"
run
for link in "${keyring_links[@]}"; do
    expect_state "${link##*/}" masked
    if [[ ! -L "$root/etc/systemd/user/$link" ]]; then
        echo "not ok - $scenario/$scope: upgrade must preserve $link" >&2
        rc=1
    fi
done
if ! cmp -s "$state_dir/preset-removals" <(printf 'user %s\n' "${keyring_links[@]}"); then
    echo "not ok - $scenario/$scope: reconcile must record both keyring removals" >&2
    rc=1
fi
report_removals
if [[ -e "$legacy_dir/etc-drift.report" || -e "$legacy_dir/etc-drift.hash" ]]; then
    echo "not ok - $scenario/$scope: the masked keyring units must not report drift" >&2
    rc=1
else
    echo "ok - $scenario/$scope: neither masked keyring unit reported drift"
fi

# A real policy removal from the same target is still reported.
: > "$manifest"
run
report_removals
if ! cmp -s "$legacy_dir/etc-drift.report" <(printf 'P\tuser %s\n' "$other_link"); then
    echo "not ok - $scenario/$scope: drift report must keep other user policy removals" >&2
    rc=1
fi

scanner_socket() {
    cp "$vendor/system/default.target" "$vendor/system/sockets.target"
    printf '[Socket]\nListenStream=6566\nAccept=yes\n[Install]\nWantedBy=sockets.target\n' > "$vendor/system/saned.socket"
    printf '[Install]\nAlso=saned.socket\n' > "$vendor/system/saned@.service"
}
scanner_preset="$repo/shared/floe/tree/usr/lib/systemd/system-preset/09-floe-scanner.preset"

# With no previous manifest, reconciliation only seeds its snapshot.
setup fresh-scanner-default system
scanner_socket
cp "$scanner_preset" "$vendor/system-preset/"
ctl preset-all
write_manifest
run
expect_state saned.socket disabled
report_removals
if [[ -s "$state_dir/preset-removals" || -e "$legacy_dir/etc-drift.report" || -e "$legacy_dir/etc-drift.hash" ]]; then
    echo "not ok - $scenario/$scope: no drift report for the fresh scanner default" >&2
    rc=1
fi

# New-install defaults remove these manifest lines without changing existing
# enablement or suppressing other SSH and scanner link removals.
setup new-install-defaults-upgrade system
old_defaults=(multi-user.target.wants/ssh.service sockets.target.wants/ssh.socket sshd.service
              sockets.target.wants/saned.socket)
other_links=(other.target.wants/ssh.service other.target.wants/saned.socket)
cp "$vendor/system/default.target" "$vendor/system/multi-user.target"
unit ssh.service multi-user.target
printf 'Alias=sshd.service\n' >> "$vendor/system/ssh.service"
printf '[Socket]\nListenStream=22\n[Install]\nWantedBy=sockets.target\n' > "$vendor/system/ssh.socket"
scanner_socket
write_manifest "${old_defaults[@]}" "${other_links[@]}"
ctl enable ssh.service ssh.socket saned.socket
run
cp "$scanner_preset" "$vendor/system-preset/"
write_manifest "${other_links[@]}"
run
if ! cmp -s "$state_dir/preset-removals" <(printf 'system %s\n' "${old_defaults[@]}" | LC_ALL=C sort); then
    echo "not ok - $scenario/$scope: reconcile must still record all default removals" >&2
    rc=1
fi
report_removals
if [[ -e "$legacy_dir/etc-drift.report" || -e "$legacy_dir/etc-drift.hash" ]]; then
    echo "not ok - $scenario/$scope: no drift report for the old SSH and scanner defaults" >&2
    rc=1
fi
expect_state ssh.service enabled
expect_state ssh.socket enabled
expect_state sshd.service alias
expect_state saned.socket enabled
: > "$manifest"
run
mkdir -p "$root/pristine-etc/sane.d" "$root/etc/sane.d"
printf '# no clients configured\n' > "$root/pristine-etc/sane.d/saned.conf"
printf 'scanner-client.example\n' > "$root/etc/sane.d/saned.conf"
report_removals
if ! cmp -s "$legacy_dir/etc-drift.report" <({
    printf 'M\tsane.d/saned.conf\n'
    printf 'P\tsystem %s\n' "${other_links[@]}" | LC_ALL=C sort
}); then
    echo "not ok - $scenario/$scope: other link removals and local scanner edits must still be reported" >&2
    rc=1
fi

# A persistent failure must not block other units or the removal report,
# nor re-enable a successfully preset unit after an administrator disables it.
# The real preset creates the alias once the failure stops; the alias entry
# sorts before its unit but is not itself a preset target.
setup retry system
printf 'system default.target.wants/removed.service\n' > "$root/expected-removals"
cp "$root/expected-removals" "$state_dir/enablement-manifest.applied"
for name in before retry z-after; do
    unit "$name.service" default.target
done
printf 'Alias=alias.service\n' >> "$vendor/$scope/retry.service"
write_manifest alias.service default.target.wants/{before,retry,z-after}.service
for boot in 1 2; do
    if ! FAIL_PRESET=retry.service run > "$root/boot.log" 2>&1; then
        echo "not ok - $scenario/$scope: one failed preset aborted boot $boot reconciliation" >&2
        rc=1
    fi
    cat "$root/boot.log"
    if ! grep -Fxq 'injected preset failure for retry.service' "$root/boot.log"; then
        echo "not ok - $scenario/$scope: missing preset attempt on boot $boot" >&2
        rc=1
    fi
    if grep -Fxq 'applying new enablement policy: system alias.service' "$root/boot.log"; then
        echo "not ok - $scenario/$scope: a top-level alias is not a preset target" >&2
        rc=1
    fi
    if ! cmp -s "$manifest" "$state_dir/enablement-manifest.applied" ||
        ! cmp -s "$root/expected-removals" "$state_dir/preset-removals"; then
        echo "not ok - $scenario/$scope: snapshot or removal report wrong on boot $boot" >&2
        rc=1
    fi
    expect_state retry.service disabled
    expect_state z-after.service enabled
    if [[ "$boot" == 1 ]]; then
        expect_state before.service enabled
        ctl disable before.service
    else
        expect_state before.service disabled
    fi
done
run
expect_state retry.service enabled
expect_state alias.service alias
expect_state before.service disabled
ctl disable retry.service
run
expect_state retry.service disabled

# An administrator can override the image's enable preset locally. A normal
# (non-enable-only) preset would disable this already enabled unit.
setup enable-only system
: > "$state_dir/enablement-manifest.applied"
unit local.service default.target
ctl enable local.service
mkdir "$root/etc/systemd/system-preset"
printf 'disable local.service\n' > "$root/etc/systemd/system-preset/00-local.preset"
write_manifest default.target.wants/local.service
run
expect_state local.service enabled
exit "$rc"
