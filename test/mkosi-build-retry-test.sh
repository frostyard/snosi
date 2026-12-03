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

mkdir -p "$work/bin" "$work/fail-tee"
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

summary='E: Unable to fetch some archives, maybe run apt update or try with --fix-missing?'
mkosi_exit='‣ [base] "apt-get -o APT::Architecture=amd64 -o APT::Architectures=amd64 -o APT::Install-Recommends=false -o APT::Immediate-Configure=off -o APT::Get::Assume-Yes=true -o APT::Get::AutomaticRemove=true -o APT::Get::Allow-Change-Held-Packages=true -o APT::Get::Allow-Remove-Essential=true -o APT::Sandbox::User=root -o Acquire::AllowReleaseInfoChange=true -o Acquire::Check-Valid-Until=false -o Dir::Cache=/var/cache/apt -o Dir::State=/buildroot/var/lib/apt -o Dir::State::lists=/var/lib/apt/lists/ -o Dir::Log=/var/log/apt -o Dir::State::Status=/buildroot/var/lib/dpkg/status -o Dir::Bin::DPkg=/usr/bin/dpkg -o Debug::NoLocking=true -o DPkg::Options::=--root=/buildroot -o DPkg::Options::=--force-unsafe-io -o DPkg::Options::=--force-architecture -o DPkg::Options::=--force-depends -o DPkg::Options::=--no-debsig -o DPkg::Use-Pty=false -o DPkg::Install::Recursive::Minimum=1000 -o pkgCacheGen::ForceEssential=, install --reinstall pkg-a pkg-b" returned non-zero exit code 100.'
mkosi_tail='‣ [base] (sandbox command omitted, rerun with --debug to see the full sandbox command.)'
archive_reset='E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  OpenSSL system call error: error:80000068:system library::Connection reset by peer  - openssl (104: Connection reset by peer) [IP: 1.2.3.4 443]'
archive_broken='E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  OpenSSL system call error: error:80000020:system library::Broken pipe  - openssl (32: Broken pipe) [IP: 1.2.3.4 443]'
emit_retryable() {
    local archive=$1
    touch "$STUB_OUTPUT/partial"
    echo "$archive" >&2
    echo "$summary" >&2
    echo "$mkosi_exit" >&2
    echo "$mkosi_tail" >&2
}
emit_bad_failure() {
    touch "$STUB_OUTPUT/partial"
    echo "$1" >&2
    echo "$summary" >&2
    echo "$mkosi_exit" >&2
}

case "$STUB_MODE" in
    success) touch "$STUB_OUTPUT/final"; exit 0 ;;
    reset|broken|captured)
        if (( count == 1 )); then
            if [[ "$STUB_MODE" == broken ]]; then emit_retryable "$archive_broken"; else emit_retryable "$archive_reset"; fi
            exit 100
        fi
        touch "$STUB_OUTPUT/final"; exit 0 ;;
    reset-twice)
        emit_retryable "$archive_reset"
        exit 100 ;;
    missing-summary)
        touch "$STUB_OUTPUT/partial"
        echo "$archive_reset" >&2
        echo "$mkosi_exit" >&2
        exit 100 ;;
    later-fatal)
        emit_retryable "$archive_reset"
        echo 'E: A later unrelated fatal error' >&2
        exit 100 ;;
    summary-first)
        touch "$STUB_OUTPUT/partial"
        echo "$summary" >&2
        echo "$archive_reset" >&2
        echo "$mkosi_exit" >&2
        exit 100 ;;
    non-archive-host)
        emit_bad_failure 'E: Failed to fetch https://deb.debian.org.evil/debian/pool/main/p/pkg/pkg_1_amd64.deb  OpenSSL system call error: error:80000068:system library::Connection reset by peer  - openssl (104: Connection reset by peer) [IP: 1.2.3.4 443]'
        exit 100 ;;
    non-archive-path)
        emit_bad_failure 'E: Failed to fetch https://deb.debian.org/debian-security/pool/main/p/pkg/pkg_1_amd64.deb  OpenSSL system call error: error:80000068:system library::Connection reset by peer  - openssl (104: Connection reset by peer) [IP: 1.2.3.4 443]'
        exit 100 ;;
    stray-matching)
        emit_bad_failure 'E: Failed to fetch https://deb.debian.org/debian/pool/main/p/pkg/pkg_1_amd64.deb  OpenSSL system call error: error:80000068:system library::Connection reset by peer  - openssl (104: Connection reset by peer) [IP: 1.2.3.4 443]'
        echo 'E: Failed to fetch https://deb.debian.org/debian/pool/main/p/other/other_1_amd64.deb  404  Not Found' >&2
        exit 100 ;;
    dists-reset)
        touch "$STUB_OUTPUT/partial"
        echo 'E: Failed to fetch https://deb.debian.org/debian/dists/stable/InRelease  OpenSSL system call error: error:80000068:system library::Connection reset by peer  - openssl (104: Connection reset by peer) [IP: 1.2.3.4 443]' >&2
        echo "$summary" >&2
        echo "$mkosi_exit" >&2
        echo "$mkosi_tail" >&2
        exit 100 ;;
    footer-before)
        touch "$STUB_OUTPUT/partial"
        echo "$archive_reset" >&2
        echo "$mkosi_exit" >&2
        echo "$summary" >&2
        echo "$mkosi_tail" >&2
        exit 100 ;;
    unrelated-footer)
        touch "$STUB_OUTPUT/partial"
        echo "$archive_reset" >&2
        echo "$summary" >&2
        echo '‣ [base] "make install" returned non-zero exit code 100.' >&2
        echo "$mkosi_tail" >&2
        exit 100 ;;
    extra-footer)
        emit_retryable "$archive_reset"
        echo '‣ [base] "make install" returned non-zero exit code 100.' >&2
        exit 100 ;;
    wrong-status)
        emit_retryable "$archive_reset"
        exit "${STUB_STATUS:-1}" ;;
    mixed)
        touch "$STUB_OUTPUT/partial"
        echo "$archive_reset" >&2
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

cat >"$work/fail-tee/tee" <<'EOF'
#!/bin/bash
cat >"$1"
exit 1
EOF
chmod +x "$work/fail-tee/tee"

run_case() {
    local name=$1 mode=$2 tee_fail=${3:-0}
    local dir="$work/$name"
    local path="$work/bin"
    mkdir -p "$dir/output"
    : >"$dir/log"
    : >"$dir/clean"
    if [[ "$tee_fail" == 1 ]]; then path="$work/fail-tee:$path"; fi
    set +e
    OUT=$(env \
        PATH="$path:$PATH" \
        STUB_LOG="$dir/log" \
        STUB_CLEAN="$dir/clean" \
        STUB_COUNT="$dir/count" \
        STUB_OUTPUT="$dir/output" \
        STUB_MODE="$mode" \
        STUB_CLEAN_FAIL="${STUB_CLEAN_FAIL:-0}" \
        STUB_STATUS="${STUB_STATUS:-100}" \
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
assert_eq 'captured shape: one package .deb archive error' 1 "$(printf '%s\n' "$OUT" | grep -Ec '^E: Failed to fetch https://deb\.debian\.org/debian/pool/.*\.deb  OpenSSL system call error: .*Connection reset by peer' || true)"
assert_eq 'captured shape: one apt-get install failure footer' 1 "$(printf '%s\n' "$OUT" | grep -Ec '^‣ \[[^]]*\] "apt-get .* install .*" returned non-zero exit code 100\.$' || true)"
assert_eq 'captured shape: one benign trailing diagnostic' 1 "$(printf '%s\n' "$OUT" | grep -Ec '^‣ \[[^]]*\] \(sandbox command omitted, rerun with --debug to see the full sandbox command\.\)$' || true)"

run_case broken broken
assert_eq 'broken pipe: retried to success' 0 "$RC"
assert_eq 'broken pipe: two builds' 2 "$BUILDS"
assert_absent 'broken pipe: partial output cleaned' "$work/broken/output/partial"

run_case captured captured
assert_eq 'captured footer: retried to success' 0 "$RC"
assert_eq 'captured footer: two builds' 2 "$BUILDS"
assert_eq 'captured footer: one cleanup' 1 "$CLEANS"
assert_eq 'captured footer: comma argument retained' 1 "$(printf '%s\n' "$OUT" | grep -Fc 'pkgCacheGen::ForceEssential=, install --reinstall pkg-a pkg-b" returned non-zero exit code 100.' || true)"

for mode in missing-summary later-fatal summary-first non-archive-host non-archive-path stray-matching dists-reset footer-before unrelated-footer extra-footer mixed permanent tls; do
    run_case "$mode" "$mode"
    assert_eq "$mode: fail closed" 100 "$RC"
    assert_eq "$mode: one build" 1 "$BUILDS"
    assert_eq "$mode: no cleanup" 0 "$CLEANS"
done

run_case reset-twice reset-twice
assert_eq 'second failure: original status propagates' 100 "$RC"
assert_eq 'second failure: exactly two builds' 2 "$BUILDS"
assert_eq 'second failure: one cleanup' 1 "$CLEANS"

STUB_STATUS=1 run_case wrong-status-1 wrong-status
assert_eq 'status 1: fail closed' 1 "$RC"
assert_eq 'status 1: one build' 1 "$BUILDS"
assert_eq 'status 1: no cleanup' 0 "$CLEANS"

STUB_STATUS=101 run_case wrong-status-101 wrong-status
assert_eq 'status 101: fail closed' 101 "$RC"
assert_eq 'status 101: one build' 1 "$BUILDS"

run_case interrupt interrupt
assert_eq 'interruption: status preserved' 130 "$RC"
assert_eq 'interruption: no retry' 1 "$BUILDS"

run_case tee-fail reset 1
assert_eq 'tee failure: original status preserved' 100 "$RC"
assert_eq 'tee failure: no retry' 1 "$BUILDS"
assert_eq 'tee failure: no cleanup' 0 "$CLEANS"
[[ "$OUT" == *'output capture failed'* ]] && pass 'tee failure: reports unreliable capture' || fail 'tee failure: reports unreliable capture'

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
