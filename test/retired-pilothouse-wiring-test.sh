#!/usr/bin/env bash
# Guard for a retired sysext: Pilothouse (frostyard/pilothouse) is archived and
# no longer a Snosi build input. This test asserts that no build, install or
# update wiring for it comes back, and that the names that may stay (accepted
# ADRs, historical plans, append-only correction records and the problem-report
# schema shared with core) are the only tracked mentions left.
#
# Failure modes it covers:
#   1. the sysext image directory or a base sysupdate registration returns
#   2. the root mkosi.conf lists it again as a build dependency
#   3. a checksum pin, a dependency-bump workflow or a validate step returns
#   4. the test registry or the sysext docs table claims it again
#   5. a tracked file outside the documented allowlist mentions the name
#
# Hermetic: no network, no root, no image build, no fixture extraction.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

name='pilothouse'

PASS=0
FAIL=0
pass() {
    PASS=$((PASS + 1))
    printf 'ok - %s\n' "$1"
}
fail() {
    FAIL=$((FAIL + 1))
    printf 'not ok - %s\n' "$1" >&2
}

# check_absent <description> <file> [grep -E pattern] -- the pattern defaults to
# the retired name, case-insensitively.
check_absent() {
    local description=$1 path=$2 pattern=${3:-$name}
    if [[ ! -e "$path" ]]; then
        fail "$description (missing $path)"
    elif grep -qiE -- "$pattern" "$path"; then
        fail "$description"
    else
        pass "$description"
    fi
}

# --- 1. build inputs -------------------------------------------------------

if [[ -e mkosi.images/pilothouse ]]; then
    fail 'mkosi.images/pilothouse is absent'
else
    pass 'mkosi.images/pilothouse is absent'
fi

sysupdate_registration="$(find mkosi.images/base/mkosi.extra/usr/lib -maxdepth 1 \
    -name "sysupdate.${name}.d" -print -quit)"
if [[ -n "$sysupdate_registration" ]]; then
    fail "no base sysupdate registration for the retired sysext (found $sysupdate_registration)"
else
    pass 'no base sysupdate registration for the retired sysext'
fi

# The image list is mkosi's own build input: a name here builds and publishes
# the sysext again.
image_list="$(sed -n '/^Dependencies=/,/^$/p' mkosi.conf)"
if grep -qxE "[[:space:]]+${name}" <<<"$image_list"; then
    fail 'root mkosi.conf Dependencies= does not list the retired sysext'
else
    pass 'root mkosi.conf Dependencies= does not list the retired sysext'
fi

# --- 2. pins, update wiring and CI steps -----------------------------------

if jq -e ".${name} == null" shared/download/sysext-checksums.json >/dev/null; then
    pass 'shared/download/sysext-checksums.json has no pin for it'
else
    fail 'shared/download/sysext-checksums.json has no pin for it'
fi

check_absent 'check-dependencies.yml does not pin or bump it' \
    .github/workflows/check-dependencies.yml
check_absent 'validate.yml does not run a sysext test for it' \
    .github/workflows/validate.yml 'test/pilothouse-'

removed_tests="$(find test -maxdepth 1 -type f -name "*${name}*" \
    ! -name 'retired-pilothouse-wiring-test.sh' -print)"
if [[ -n "$removed_tests" ]]; then
    fail "the sysext test script is gone (found $(printf '%s ' "$removed_tests"))"
else
    pass 'the sysext test script is gone'
fi

check_absent 'the test registry carries no row for the removed sysext test' \
    test/registry.tsv "^${name}-"

# --- 3. docs claims --------------------------------------------------------

check_absent 'the Current Sysexts table has no row for it' \
    docs/design/sysexts.md "^\|\s*\*\*${name}\*\*"
# The design doc may keep exactly one section for it: the retirement note that
# documents the supported disable/remove action, like `### readd (retired)`.
stray_headings="$(grep -E "^### ${name}" docs/design/sysexts.md \
    | grep -vx "### ${name} (retired)" || true)"
if [[ -n "$stray_headings" ]]; then
    fail "the design doc documents the sysext only as retired (found: $stray_headings)"
else
    pass 'the design doc documents the sysext only as retired'
fi

# --- 4. tracked-file audit ------------------------------------------------
#
# These names may stay: accepted ADRs are immutable apart from status and
# successor pointers; plans and .memory/corrections records are historical and
# append-only; the problem-report app_id is core's schema enum, which the
# collector and its fixtures mirror byte for byte; the design doc keeps only the
# retirement note, which its own heading check above constrains. The guard itself
# and the files that name the guard are excluded by construction.
allowed_prefixes=(
    'docs/adr/'
    'docs/plans/'
    '.memory/corrections/'
    'test/fixtures/snosi-health/schema/v1.json'
    'test/fixtures/snosi-health/base/events.json'
    'mkosi.images/base/mkosi.extra/usr/bin/snosi-health'
    'test/snosi-health-test.sh'
    'test/registry.tsv'
    'test/retired-pilothouse-wiring-test.sh'
    '.github/workflows/validate.yml'
    'docs/design/sysexts.md'
)

if git rev-parse --git-dir >/dev/null 2>&1; then
    unexpected=()
    while IFS= read -r path; do
        keep=0
        for prefix in "${allowed_prefixes[@]}"; do
            if [[ "$path" == "$prefix"* ]]; then keep=1; break; fi
        done
        ((keep)) || unexpected+=("$path")
    done < <(git grep -I -i -l -e "$name" -- . || true)
    if ((${#unexpected[@]} == 0)); then
        pass 'only the documented historical and schema paths mention the retired name'
    else
        fail "unexpected tracked mentions: ${unexpected[*]}"
    fi
else
    pass 'tracked-file audit skipped outside a git checkout'
fi

printf '# Summary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
