#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# A sysext refresh that brings in another incusd restarts incus.service, and
# nothing else (ADR-0047):
#  - the script asks systemd for one thing only, a try-restart of
#    incus.service, and only when the running incusd differs from the merged one;
#  - systemd-sysext gets its trigger from the extension itself, so it arrives
#    with the new extension on a base image that knows nothing of it;
#  - the unit can never hold up the boot-time merge that waits for it.
# The daemon is a real process, read through /proc; systemctl is a PATH stub.
# No root, network or image build.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
image="$root/mkosi.images/incus"
lib="$image/mkosi.extra/usr/lib"
script="$lib/incus/incus-restart-if-changed"
unit="$lib/systemd/system/incus-restart-if-changed.service"
release="$lib/extension-release.d/extension-release.incus"
work=$(mktemp -d)
daemon=0
stop_daemon() {
    if ((daemon)); then
        kill "$daemon" 2>/dev/null || true
        wait "$daemon" 2>/dev/null || true
    fi
    daemon=0
}
trap 'stop_daemon; rm -rf "$work"' EXIT

test_number=0
failures=0
check() { # description command...
    local desc=$1
    shift
    test_number=$((test_number + 1))
    if "$@"; then
        echo "ok $test_number - $desc"
    else
        echo "not ok $test_number - $desc"
        failures=$((failures + 1))
    fi
}

merged="$work/root/usr/incus/bin/incusd"
mkdir -p "$work/bin" "$(dirname "$merged")"
cat >"$work/bin/systemctl" <<'STUB'
#!/bin/bash
case $* in
"show --property=MainPID --value incus.service") echo "$FAKE_MAINPID" ;;
"show --property=ActiveState --value incus.service") echo "$FAKE_STATE" ;;
*) echo "$*" >>"$FAKE_CALLS" ;;
esac
STUB
chmod +x "$work/bin/systemctl"

# The fake daemon is a copy of bash that blocks in a builtin. Do not copy a
# coreutils program: where coreutils is one multi-call binary (Ubuntu's uutils),
# it picks the program by its name and exits under another one.
# The fake wrapper is a script, as in the package, and also called incusd: its
# process has that name but runs the shell.
# The daemon's path has no /usr, as the kernel shows it after a refresh has
# detached the overlay on /usr that it was started from.
binary="$work/old/incus/bin/incusd"
wrapper="$work/old/incus/lib/systemd/incusd"
mkdir -p "$(dirname "$binary")" "$(dirname "$wrapper")"
mkfifo "$work/hold"
# Opened read-write, the FIFO never gives a line or an end of file.
printf '#!/bin/bash\nread -r _ <>"$1"\n' >"$wrapper"
chmod +x "$wrapper"
start_daemon() { # command...: run it as the main process
    stop_daemon
    "$@" "$work/hold" &
    daemon=$!
    local i
    for ((i = 0; i < 100; i++)); do
        # Gone already: its own error is on stderr.
        kill -0 "$daemon" 2>/dev/null || break
        [[ $(cat "/proc/$daemon/comm") == incusd ]] && return 0
        sleep 0.05
    done
    echo "the fake daemon did not start" >&2
    exit 1
}
start_incusd() {
    rm -f "$binary"
    cp "$BASH" "$binary"
    # shellcheck disable=SC2016 # the copy expands $1
    start_daemon "$binary" -c 'read -r _ <>"$1"' incusd
}
merge() { # what is appended to the binary: another "version"
    rm -f "$merged"
    cp "$BASH" "$merged"
    printf '%s' "${1:-}" >>"$merged"
}
run() { # main pid, ActiveState -> sets status, calls
    : >"$work/calls"
    status=0
    FAKE_MAINPID=$1 FAKE_STATE=$2 FAKE_CALLS="$work/calls" INCUS_SYSEXT_ROOT="$work/root" \
        PATH="$work/bin:$PATH" "$script" >"$work/out" 2>&1 || status=$?
    calls=$(<"$work/calls")
}
restarted() { [[ $status == 0 && $calls == "--no-block try-restart incus.service" ]]; }
untouched() { [[ $status == 0 && -z $calls ]]; }

start_incusd
merge other-version
run "$daemon" active
check "another incusd was merged: restarts incus.service only, without waiting" restarted

rm "$binary"
run "$daemon" active
check "the old binary is gone from disk: still restarts" restarted

start_incusd
merge
run "$daemon" active
check "the same incusd in a new file: no restart" untouched

merge other-version
run 0 inactive
check "incus.service is not running: not started" untouched

start_daemon "$wrapper"
run "$daemon" active
check "the wrapper, also called incusd, has not started it yet: no restart" untouched

# The wrapper has started incusd, and ExecStartPost= (waitready) still runs.
start_incusd
run "$daemon" activating
check "another incusd was merged during startup: no restart" untouched
run "$daemon" active
check "startup is over, at the next refresh: restarts" restarted

start_incusd
rm "$merged"
run "$daemon" active
unreadable() { [[ $status != 0 && -z $calls ]]; }
check "no merged incusd to compare with: fails without a restart" unreadable

# --- wiring: lines without comments ------------------------------------------
settings() { grep -Ev '^[[:space:]]*(#|$)' "$1"; }
has() { grep -qxF "$2" < <(settings "$1"); }
lacks() { ! settings "$1" | grep -E "$2"; }

restart_key() {
    [[ $(settings "$release" | grep -E '^EXTENSION_(RESTART|RELOAD_OR_RESTART)_UNITS=') == \
        "EXTENSION_RESTART_UNITS=incus-restart-if-changed.service" ]]
}
check "the extension makes systemd-sysext restart this unit and no other" restart_key
check "the unit runs the script" has "$unit" "ExecStart=/usr/lib/incus/incus-restart-if-changed"
check "the unit is a oneshot" has "$unit" "Type=oneshot"
check "boot: the unit does not wait for sysinit.target" has "$unit" "DefaultDependencies=no"
check "boot: the unit waits for and pulls in no other unit" \
    lacks "$unit" '^(After|Requires|Requisite|Wants|BindsTo|PartOf|Upholds)='
check "the unit is not enabled on its own" lacks "$unit" '^\[Install\]'
not_activated() {
    ! grep -rl --exclude="$(basename "$unit")" 'incus-restart-if-changed' "$lib/systemd"
}
check "no preset or Upholds= starts the unit" not_activated
for path in "$script" "$unit"; do
    check "required-paths.txt pins ${path##*/}" \
        has "$image/required-paths.txt" "/usr/lib/${path#"$lib"/}"
done

echo "1..$test_number"
((failures == 0))
