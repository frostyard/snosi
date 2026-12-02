#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Root-free, network-free fixture for scripts/mkosi-build-retry.sh.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="$ROOT_DIR/scripts/mkosi-build-retry.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

PASS=0
FAIL=0
pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }
assert_eq() {
    local description=$1 expected=$2 actual=$3
    if [[ "$actual" == "$expected" ]]; then pass "$description"; else fail "$description (got '$actual')"; fi
}
assert_absent() {
    local description=$1 path=$2
    if [[ ! -e "$path" ]]; then pass "$description"; else fail "$description ($path remains)"; fi
}

mkdir -p "$work/bin"
cat >"$work/bin/mkosi" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$STUB_LOG"
last=${!#}
if [[ "$last" == clean ]]; then
    printf 'clean\n' >>"$STUB_CLEAN"
    rm -f "$STUB_OUTPUT/partial"
    [[ "${STUB_CLEAN_FAIL:-0}" == 1 ]] && exit 1
    exit 0
fi
if [[ "$last" != build ]]; then exit 2; fi
count=$(($(cat "$STUB_COUNT" 2>/dev/null || echo 0) + 1))
printf '%s\n' "$count" >"$STUB_COUNT"
if [[ -e "$STUB_OUTPUT/partial" ]]; then
    echo 'partial output leaked into the retry' >&2
    exit 99
fi
case "$STUB_MODE" in
    success) touch "$STUB_OUTPUT/final"; exit 0 ;;
    reset|broken)
        if (( count == 1 )); then
            touch "$STUB_OUTPUT/partial"
            if [[ "$STUB_MODE" == reset ]]; then
                echo 'E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  OpenSSL system call error: error:80000068:system library::Connection reset by peer  - openssl (104: Connection reset by peer) [IP: 1.2.3.4 443]' >&2
            else
                echo 'E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  OpenSSL system call error: error:80000020:system library::Broken pipe  - openssl (32: Broken pipe) [IP: 1.2.3.4 443]' >&2
            fi
            echo 'E: Unable to fetch some archives, maybe run apt update or try with --fix-missing?' >&2
            exit 100
        fi
        touch "$STUB_OUTPUT/final"; exit 0 ;;
    reset-twice)
        touch "$STUB_OUTPUT/partial"
        echo 'E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  Connection reset by peer' >&2
        echo 'E: Unable to fetch some archives, maybe run apt update or try with --fix-missing?' >&2
        exit 100 ;;
    mixed)
        touch "$STUB_OUTPUT/partial"
        echo 'E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  Connection reset by peer' >&2
        echo 'E: Failed to fetch https://example.com/other.deb  404  Not Found' >&2
        exit 100 ;;
    permanent)
        echo 'E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  404  Not Found' >&2
        exit 100 ;;
    tls)
        echo 'E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  Certificate verification failed' >&2
        exit 100 ;;
    interrupt) exit 130 ;;
    *) exit 2 ;;
esac
EOF
chmod +x "$work/bin/mkosi"

run_case() {
    local name=$1 mode=$2
    local dir="$work/$name"
    mkdir -p "$dir/output"
    : >"$dir/log"
    : >"$dir/clean"
    set +e
    OUT=$(env \
        PATH="$work/bin:$PATH" \
        STUB_LOG="$dir/log" \
        STUB_CLEAN="$dir/clean" \
        STUB_COUNT="$dir/count" \
        STUB_OUTPUT="$dir/output" \
        STUB_MODE="$mode" \
        STUB_CLEAN_FAIL="${STUB_CLEAN_FAIL:-0}" \
        bash "$HELPER" mkosi --release forky build 2>&1)
    RC=$?
    set -e
    BUILDS=$(cat "$dir/count" 2>/dev/null || echo 0)
    CLEANS=$(wc -l <"$dir/clean" 2>/dev/null || echo 0)
}

run_case success success
assert_eq 'success: exit 0' 0 "$RC"
assert_eq 'success: one build' 1 "$BUILDS"
assert_eq 'success: no cleanup' 0 "$CLEANS"

run_case reset reset
assert_eq 'reset: retried to success' 0 "$RC"
assert_eq 'reset: two builds' 2 "$BUILDS"
assert_eq 'reset: one cleanup' 1 "$CLEANS"
assert_absent 'reset: partial output cleaned before retry' "$work/reset/output/partial"
[[ -f "$work/reset/output/final" ]] && pass 'reset: final output produced' || fail 'reset: final output produced'
[[ "$OUT" == *'retrying once after a terminal Debian archive transport failure'* ]] && pass 'reset: retry diagnostics' || fail 'reset: retry diagnostics'
[[ $(sed -n '2p' "$work/reset/log") == *'--release forky clean'* ]] && pass 'reset: clean keeps configuration arguments' || fail 'reset: clean keeps configuration arguments'

run_case broken broken
assert_eq 'broken pipe: retried to success' 0 "$RC"
assert_eq 'broken pipe: two builds' 2 "$BUILDS"
assert_absent 'broken pipe: partial output cleaned' "$work/broken/output/partial"

run_case reset-twice reset-twice
assert_eq 'second failure: original status propagates' 100 "$RC"
assert_eq 'second failure: exactly two builds' 2 "$BUILDS"
assert_eq 'second failure: one cleanup' 1 "$CLEANS"

run_case mixed mixed
assert_eq 'mixed failures: fail closed' 100 "$RC"
assert_eq 'mixed failures: one build' 1 "$BUILDS"
assert_eq 'mixed failures: no cleanup' 0 "$CLEANS"

run_case permanent permanent
assert_eq 'permanent download: fail closed' 100 "$RC"
assert_eq 'permanent download: one build' 1 "$BUILDS"

run_case tls tls
assert_eq 'TLS trust: fail closed' 100 "$RC"
assert_eq 'TLS trust: one build' 1 "$BUILDS"

run_case interrupt interrupt
assert_eq 'interruption: status preserved' 130 "$RC"
assert_eq 'interruption: no retry' 1 "$BUILDS"

STUB_CLEAN_FAIL=1 run_case clean-fail reset
assert_eq 'cleanup failure: original status preserved' 100 "$RC"
assert_eq 'cleanup failure: no retry' 1 "$BUILDS"
assert_eq 'cleanup failure: one attempted cleanup' 1 "$CLEANS"
[[ "$OUT" == *'cleanup failed; not retrying'* ]] && pass 'cleanup failure: reports limitation' || fail 'cleanup failure: reports limitation'

if (( FAIL > 0 )); then
    echo "mkosi-build-retry-test: $FAIL failure(s), $PASS pass(es)" >&2
    exit 1
fi
echo "mkosi-build-retry-test: $PASS pass(es)"
