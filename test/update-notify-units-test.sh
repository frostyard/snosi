#!/bin/bash
# Fixture suite for the bootc staged-update notification units.
#
#   The /run/snosi/update-staged semaphore persists until the applying
#   reboot BY DESIGN, and systemd's level-triggered path conditions
#   (PathExists=, PathExistsGlob=, DirectoryNotEmpty=) re-arm every time
#   the triggered oneshot exits -- an infinite retrigger loop that runs
#   into the path trigger limit (200 in 2s) and permanently fails the
#   watcher with 'trigger-limit-hit'. (The earlier StartLimitIntervalSec=0
#   fix had only unmasked this second limiter.) The notify path units must
#   therefore stay edge-triggered (PathModified= only), and the
#   login-while-pending case must be covered by a static
#   graphical-session.target.wants/ link on the SERVICE, which is
#   condition- and ack-gated.
#
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
base_user="$root/mkosi.images/base/mkosi.extra/usr/lib/systemd/user"

test_number=0
failures=0

ok() { test_number=$((test_number + 1)); echo "ok $test_number - $1"; }
fail() {
    test_number=$((test_number + 1)); failures=$((failures + 1))
    echo "not ok $test_number - $1"
}

    dir="$base_user"; name="bootc-update-notify"
    path_unit="$dir/$name.path"
    svc_unit="$dir/$name.service"

    if grep -qE '^(PathExists|PathExistsGlob|DirectoryNotEmpty)=' "$path_unit"; then
        fail "$name.path has no level-triggered path condition (retrigger-loops on the persistent semaphore)"
    else
        ok "$name.path has no level-triggered path condition"
    fi

    if grep -q '^PathModified=/run/snosi/update-staged$' "$path_unit"; then
        ok "$name.path watches the semaphore via PathModified="
    else
        fail "$name.path watches the semaphore via PathModified="
    fi

    for u in "$path_unit" "$svc_unit"; do
        if grep -q '^StartLimitIntervalSec=0$' "$u"; then
            ok "$(basename "$u") keeps StartLimitIntervalSec=0 (staging burst)"
        else
            fail "$(basename "$u") keeps StartLimitIntervalSec=0 (staging burst)"
        fi
    done

    if grep -q '^ConditionPathExists=/run/snosi/update-staged$' "$svc_unit"; then
        ok "$name.service is condition-gated on the semaphore"
    else
        fail "$name.service is condition-gated on the semaphore"
    fi

    for u in path service; do
        link="$dir/graphical-session.target.wants/$name.$u"
        if [[ -L "$link" && "$(readlink "$link")" == "../$name.$u" ]]; then
            ok "$name.$u has a static graphical-session.target.wants/ link"
        else
            fail "$name.$u has a static graphical-session.target.wants/ link"
        fi
    done

    if grep -q '^\[Install\]' "$path_unit" "$svc_unit"; then
        fail "$name units carry no [Install] section (static-link activation only)"
    else
        ok "$name units carry no [Install] section (static-link activation only)"
    fi

# --- notify script: ack only after a successful send ----------------------
# The login-time run races the session's notification daemon (some shells
# start in parallel with graphical-session.target). The script
# must retry notify-send, write the ack ONLY on success, and exit 0 when
# every attempt fails (so the unit never shows failed and a later trigger
# still notifies).
script="$root/mkosi.images/base/mkosi.extra/usr/libexec/bootc-update-notify"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/run"
sem="$work/run/update-staged"
printf 'image=x\ndigest=sha256:%064d\n' 7 >"$sem"
run_script() { # notify-send behavior script body
    cat >"$work/bin/notify-send" <<EOF
#!/bin/bash
$1
EOF
    chmod +x "$work/bin/notify-send"
    (
        export PATH="$work/bin:$PATH" XDG_STATE_HOME="$work/state" HOME="$work" SNOSI_NOTIFY_RETRY_DELAY=0
        # shellcheck disable=SC2030,SC2031
        sed "s|SEM=/run/snosi/update-staged|SEM=$sem|" "$script" >"$work/script"
        bash "$work/script"
    )
}
ack="$work/state/snosi/update-staged.ack"
capture='printf "%s\n" "$@" >> "'"$work"'/notice"'
if run_script "$capture" && grep -qxF "sha256:$(printf '%064d' 7)" "$ack"; then
    ok "notify script acknowledges the full digest after a successful send"
else
    fail "notify script acknowledges the full digest after a successful send"
fi
if diff -u <(printf '%s\n' '--app-name=Snow Linux' '--icon=software-update-available' \
        'System update ready' 'It will apply the next time you restart.') "$work/notice"; then
    ok "notice uses plain language with no digest or action"
else
    fail "notice uses plain language with no digest or action"
fi
rm -f "$work/notice"
if run_script "$capture" && [[ ! -e "$work/notice" ]]; then
    ok "notify script skips an already acknowledged digest"
else
    fail "notify script skips an already acknowledged digest"
fi
printf 'image=x\ndigest=sha256:%064d\n' 8 >"$sem"
if run_script "$capture" && [[ -s "$work/notice" ]] && grep -qxF "sha256:$(printf '%064d' 8)" "$ack"; then
    ok "notify script sends another notice when the digest changes"
else
    fail "notify script sends another notice when the digest changes"
fi
rm -f "$ack"
if run_script 'echo 1 >> "'"$work"'/calls"; [[ $(wc -l < "'"$work"'/calls") -ge 2 ]]' \
    && [[ -f "$ack" && $(wc -l <"$work/calls") -eq 2 ]]; then
    ok "notify script retries notify-send until the daemon answers"
else
    fail "notify script retries notify-send until the daemon answers"
fi
rm -f "$ack" "$work/calls"
if run_script 'exit 1'; then
    if [[ ! -e "$ack" ]]; then
        ok "notify script exits 0 without an ack when every send fails"
    else
        fail "notify script must not ack an unsent notification"
    fi
else
    fail "notify script exits 0 when every send fails (no spurious failed unit)"
fi

echo
echo "# Results: $((test_number - failures)) passed, $failures failed, $test_number total"
((failures == 0))
