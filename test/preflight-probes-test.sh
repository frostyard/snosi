#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Offline fixture coverage for the fail-closed probes the privileged/VM test
# scripts rely on (test/lib/ssh.sh ssh_port_state, test/lib/preflight.sh) and
# for the core-flatpaks traceback check. `ss` and `losetup` are PATH stubs; no
# socket, device, registry or VM is touched. Runs under pipefail.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=test/lib/ssh.sh
source "$ROOT_DIR/test/lib/ssh.sh"
# shellcheck source=test/lib/preflight.sh
source "$ROOT_DIR/test/lib/preflight.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
ORIG_PATH=$PATH
PATH="$work/bin:$PATH"

n=0 failures=0
ok() { n=$((n + 1)); echo "ok $n - $1"; }
nok() { n=$((n + 1)); failures=$((failures + 1)); echo "not ok $n - $1"; }
expect_rc() { # description want command...
    local desc=$1 want=$2 got=0
    shift 2
    "$@" || got=$?
    if [[ $got -eq $want ]]; then ok "$desc"; else nok "$desc (exit $got, want $want)"; fi
}

# ss stub: behaviour chosen by STUB_SS. The filter argument is honoured so a
# listener on another port does not count.
cat >"$work/ss-stub" <<'STUB'
#!/bin/bash
case ${STUB_SS:-} in
    fail) echo "ss: netlink error" >&2; exit 1 ;;
    listen2222)
        echo "State Recv-Q Send-Q Local Address:Port Peer Address:Port"
        if [[ " $* " == *" sport = :2222 "* ]]; then
            echo "LISTEN 0 128 0.0.0.0:2222 0.0.0.0:*"
        fi
        ;;
    *) echo "State Recv-Q Send-Q Local Address:Port Peer Address:Port" ;;
esac
STUB
chmod +x "$work/ss-stub"
cp "$work/ss-stub" "$work/bin/ss"

STUB_SS=free expect_rc "ssh port with no listener is free" 0 ssh_port_state 2222
STUB_SS=listen2222 expect_rc "ssh port with a listener is occupied" 1 ssh_port_state 2222
STUB_SS=listen2222 expect_rc "a listener on another port leaves this one free" 0 ssh_port_state 2223
STUB_SS=fail expect_rc "a failed ss is a probe failure, not free" 2 ssh_port_state 2222
STUB_SS=fail expect_rc "a failed ss is distinct from occupied" 2 ssh_port_state 2223
rm "$work/bin/ss"
mkdir "$work/empty"
bash_bin=$(command -v bash)
expect_rc "a missing ss is a probe failure, not free" 2 env PATH="$work/empty" "$bash_bin" -c \
    "source '$ROOT_DIR/test/lib/ssh.sh'; ssh_port_state 2222"

# The four harnesses must route their preflight through the shared probe and
# must keep distinct messages for the two blocked states.
for f in bootc-secure-install-test.sh bootc-secure-update-test.sh bootc-migration-test.sh bootc-update-test.sh; do
    if grep -q 'ssh_port_state' "$ROOT_DIR/test/$f" && ! grep -Eq '(^|[^_a-z])ss -' "$ROOT_DIR/test/$f" &&
        grep -q 'ss failed' "$ROOT_DIR/test/$f"; then
        ok "$f probes through ssh_port_state and reports a failed ss"
    else
        nok "$f probes through ssh_port_state and reports a failed ss"
    fi
done

# losetup stub.
cat >"$work/bin/losetup" <<'STUB'
#!/bin/bash
case ${STUB_LOSETUP:-} in
    fail) echo "losetup: cannot open /dev/loop-control" >&2; exit 1 ;;
    empty) ;;
    *) printf '/dev/loop1\n/dev/loop10\n' ;;
esac
STUB
chmod +x "$work/bin/losetup"
STUB_LOSETUP=list expect_rc "an exactly listed loop device is attached" 0 loop_device_attached /dev/loop1
STUB_LOSETUP=list expect_rc "a longer name is not an exact match" 1 loop_device_attached /dev/loop
STUB_LOSETUP=list expect_rc "an unlisted loop device is absent" 1 loop_device_attached /dev/loop2
STUB_LOSETUP=empty expect_rc "an empty listing proves the loop absent" 1 loop_device_attached /dev/loop1
STUB_LOSETUP=fail expect_rc "a failed listing cannot prove the loop absent" 2 loop_device_attached /dev/loop1

# log_lines_lack: command log checks.
log="$work/commands"
printf 'skopeo inspect --authfile a\ncosign verify\nskopeo copy --src-authfile a\n' >"$log"
expect_rc "clean first lines lack the option" 0 log_lines_lack "$log" 1 2 '--src-authfile'
expect_rc "a match in the range is found" 1 log_lines_lack "$log" 1 3 '--src-authfile'
expect_rc "a short log is insufficient evidence" 2 log_lines_lack "$log" 1 4 '--src-authfile'
expect_rc "a missing log is an inspection failure" 2 log_lines_lack "$work/nope" 1 2 '--src-authfile'
if [[ $EUID -ne 0 ]]; then
    printf 'a\nb\n' >"$work/unreadable"
    chmod 000 "$work/unreadable"
    expect_rc "an unreadable log is an inspection failure" 2 log_lines_lack "$work/unreadable" 1 2 'x'
    chmod 600 "$work/unreadable"
fi
# A grep that errors (exit 2) is not a negative match.
cat >"$work/bin/grep" <<'STUB'
#!/bin/bash
echo "grep: input error" >&2
exit 2
STUB
chmod +x "$work/bin/grep"
hash -r
expect_rc "a grep error is not a negative match" 2 log_lines_lack "$log" 1 2 '--src-authfile'
# Same erroring grep against the ss and losetup probes. Reinstall the
# succeeding ss stub (removed above) so the grep error is what is exercised,
# and assert ss itself succeeds so the 2 cannot come from a missing/failed ss.
cp "$work/ss-stub" "$work/bin/ss"
if STUB_SS=free ss -H -ltn >/dev/null 2>&1 && [[ $(command -v ss) == "$work/bin/ss" ]]; then
    ok "isolated ss stub succeeds ahead of the grep-error cases"
else
    nok "isolated ss stub succeeds ahead of the grep-error cases"
fi
STUB_SS=free expect_rc "a grep error is not a free port" 2 ssh_port_state 2222
STUB_SS=listen2222 expect_rc "a grep error is not an occupied verdict either" 2 ssh_port_state 2222
STUB_LOSETUP=list expect_rc "a grep error cannot prove a listed loop attached" 2 loop_device_attached /dev/loop1
STUB_LOSETUP=list expect_rc "a grep error cannot prove a loop absent" 2 loop_device_attached /dev/loop2
mv "$work/bin/grep" "$work/grep-error"
hash -r

# The publication test uses the helper for its absence check.
if grep -q "log_lines_lack \"\$WORK/commands\" 1 2 '--src-authfile'" "$ROOT_DIR/test/bootc-secure-publication-test.sh"; then
    ok "publication test guards the --src-authfile absence check with log_lines_lack"
else
    nok "publication test guards the --src-authfile absence check with log_lines_lack"
fi
if grep -q 'loop_device_attached' "$ROOT_DIR/test/dps-luks-cleanup-test.sh"; then
    ok "dps cleanup test checks loop absence with loop_device_attached"
else
    nok "dps cleanup test checks loop absence with loop_device_attached"
fi

# core-flatpaks: a rejection is fine, a traceback with a nonzero status is not.
# Extract the real check loop's body and run it against stub tools.
body=$(awk '/^for input in /{f=1} f{print} f&&/^done$/{exit}' "$ROOT_DIR/test/core-flatpaks-test.sh")
run_loop() { # tool-script [path]
    PATH=${2:-$ORIG_PATH} bash -c '
        set -euo pipefail
        tool=$1; ok() { echo "ok $1"; }; fail() { echo "not ok $1"; }
        '"$body" _ "$1"
}
cat >"$work/tool-reject" <<'STUB'
#!/bin/bash
echo "invalid image inspection" >&2; exit 1
STUB
cat >"$work/tool-crash" <<'STUB'
#!/bin/bash
printf 'Traceback (most recent call last):\n  File "x"\nAttributeError\n' >&2; exit 1
STUB
cat >"$work/tool-accept" <<'STUB'
#!/bin/bash
exit 0
STUB
chmod +x "$work/tool-"*
# Positive cases must run the loop to completion: exit 0 and all six
# passing lines, not merely the absence of a "not ok" line.
loop_clean() { # description tool
    local out rc=0
    out=$(run_loop "$2") || rc=$?
    if [[ -n $body && $rc -eq 0 && $(grep -c '^ok ' <<<"$out") -eq 6 && $(grep -c '^not ok' <<<"$out") -eq 0 ]]; then
        ok "$1"
    else
        nok "$1"
    fi
}
loop_clean "a clean rejection passes the traceback check on all six inputs" "$work/tool-reject"
loop_clean "an acceptance passes the traceback check on all six inputs" "$work/tool-accept"
if [[ -n $body ]] && [[ $(run_loop "$work/tool-crash" | grep -c '^not ok') -eq 6 ]]; then ok "a traceback with a nonzero exit fails every input"; else nok "a traceback with a nonzero exit fails every input"; fi
# A grep that errors must not read as "no traceback", even for a crash.
mkdir "$work/errbin"
cp "$work/grep-error" "$work/errbin/grep"
for t in crash reject; do
    out=$(run_loop "$work/tool-$t" "$work/errbin:$ORIG_PATH" || true)
    if [[ $(grep -c '^not ok' <<<"$out") -eq 6 && $(grep -c '^ok ' <<<"$out") -eq 0 ]]; then
        ok "a grep error fails every input of the traceback check ($t)"
    else
        nok "a grep error fails every input of the traceback check ($t)"
    fi
done

echo "# Results: $((n - failures)) passed, $failures failed, $n total"
[[ $failures -eq 0 ]]
