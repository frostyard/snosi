#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Static checks for absence of retired server sysext build and update
# wiring. No root, network, or image build.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECKSUMS="$ROOT_DIR/shared/download/sysext-checksums.json"

PASS=0
FAIL=0
pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

# check <description> <command...>: counts the command's status as one test.
check() {
    local description=$1
    shift
    if "$@"; then
        pass "$description"
    else
        fail "$description"
    fi
}

lacks_text() { ! grep -Fq -- "$1" "$2"; }
lacks_word() { ! grep -Ewq -- "$1" "$2"; }

check_retired() {
    local name=$1 repo=$2 deps="$ROOT_DIR/.github/workflows/check-dependencies.yml"
    check "$name: retired, no image definition" test ! -e "$ROOT_DIR/mkosi.images/$name"
    check "$name: retired, base ships no sysupdate component" \
        test ! -e "$ROOT_DIR/mkosi.images/base/mkosi.extra/usr/lib/sysupdate.$name.d"
    check "$name: retired, no pin" jq -e --arg name "$name" 'has($name) | not' "$CHECKSUMS" >/dev/null
    check "$name: retired, not in the root mkosi.conf" \
        lacks_word "$name" "$ROOT_DIR/mkosi.conf"
    check "$name: retired, no release poll" \
        lacks_text "$repo" "$deps"
    check "$name: retired, no update output" lacks_text "${name}_update" "$deps"
    check "$name: retired, no version output" lacks_text "${name}_version" "$deps"
    check "$name: retired, no update environment mapping" lacks_text "${name^^}_UPDATE" "$deps"
    check "$name: retired, no version environment mapping" lacks_text "${name^^}_VERSION" "$deps"
    check "$name: retired, no pin call" lacks_text "pin_attested $name" "$deps"
}

check_retired lodge frostyard/lodge
check_retired maild frostyard/frostmail
check_retired porterd frostyard/porter

check_retired notesd frostyard/frostnotes
check_retired frostmarks frostyard/frostmarks
check_retired readd frostyard/frostread

printf '# Results: %d passed, %d failed, %d total\n' "$PASS" "$FAIL" "$((PASS + FAIL))"
[[ $FAIL -eq 0 ]]
