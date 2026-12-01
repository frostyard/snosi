#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fixture for the zram generator policy step (frostyard/snosi#1400).
#
# The GitHub Ubuntu runner (ubuntu-26.04) also configures third-party sources
# such as packages.microsoft.com, and a 403 there made the step's plain
# `apt-get update` exit 100 before test/zram-policy-test.py ran. GitHub's
# configure-apt-sources.sh puts the signed Ubuntu archive/updates/backports
# and security stanzas in /etc/apt/sources.list.d/ubuntu.sources, with the
# mirrorlist as mirror+file:/etc/apt/apt-mirrors.txt.
#
# This test executes the real validate.yml step against a fixture APT tree
# shaped like that runner: the Microsoft fragment answers 403, and the
# Ubuntu file is available. It asserts that the install succeeds, that apt
# is given the runner's own signed Ubuntu file as its only source part for
# both calls, that a real apt readback selects the Ubuntu suites only, that
# apt's default `_apt` sandbox stays enabled, and that the policy test is
# reached. A second run makes the selected Ubuntu source fail, proving setup
# still fails when the remaining source is broken. No root, network, image
# build or real package installation.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VALIDATE="$ROOT_DIR/.github/workflows/validate.yml"
HELPER="$ROOT_DIR/scripts/apt-ubuntu-install.sh"

PASS=0
FAIL=0
pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

extract_run_step() { # workflow name output
    local workflow=$1 name=$2 output=$3
    awk -v header="      - name: $name" '
        $0 == header { in_step = 1; next }
        in_step && $0 == "        run: |" { found = 1; in_run = 1; next }
        in_run && $0 == "" { print; next }
        in_run && substr($0, 1, 10) == "          " { print substr($0, 11); next }
        in_run { exit }
        END { if (!found) exit 1 }
    ' "$workflow" >"$output"
}

if [[ ! -f $HELPER ]]; then
    echo "not ok - $HELPER is missing" >&2
    exit 1
fi
if ! command -v apt-get >/dev/null 2>&1; then
    echo 'not ok - apt-get is needed for the source-selection readback' >&2
    exit 1
fi

extract_run_step "$VALIDATE" "Test zram generator policy" "$work/step.sh" || {
    echo "not ok - the zram policy step is missing from validate.yml" >&2
    exit 1
}

# Fixture runner APT tree, following actions/runner-images
# configure-apt-sources.sh: ubuntu.sources uses the mirrorlist indirection and
# carries the security suite and Signed-By; the Microsoft fragment is present
# and would answer 403.
host_apt="$work/host-apt"
mkdir -p "$host_apt/sources.list.d"
: >"$host_apt/sources.list"
cat >"$host_apt/apt-mirrors.txt" <<'EOF'
http://azure.archive.ubuntu.com/ubuntu/	priority:1
https://security.ubuntu.com/ubuntu/	priority:3
EOF
ubuntu_sources="$host_apt/sources.list.d/ubuntu.sources"
cat >"$ubuntu_sources" <<EOF
Types: deb
URIs: mirror+file:$host_apt/apt-mirrors.txt
Suites: resolute resolute-updates resolute-backports
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: mirror+file:$host_apt/apt-mirrors.txt
Suites: resolute-security
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
cat >"$host_apt/sources.list.d/microsoft-prod.sources" <<'EOF'
Types: deb
URIs: https://packages.microsoft.com/ubuntu/26.04/prod
Suites: resolute
Components: main
Signed-By: /usr/share/keyrings/microsoft-prod.gpg
EOF

stub="$work/stub"
mkdir -p "$stub"
cat >"$stub/sudo" <<'EOF'
#!/bin/bash
exec "$@"
EOF
cat >"$stub/python3" <<'EOF'
#!/bin/bash
: >"${ZRAM_REACHED:?}"
printf 'PASS: fake zram policy\n'
EOF
cat >"$stub/apt-get" <<'EOF'
#!/bin/bash
set -u
printf '%s\n' "$*" >>"${APT_LOG:?}"

# Without per-invocation scoping apt reads the runner's own configuration,
# which includes the Microsoft fragment. Collect exactly what apt consults.
parts="${SNOSI_APT_SOURCE_ROOT:?}/sources.list.d"
list="${SNOSI_APT_SOURCE_ROOT:?}/sources.list"
prev=
for arg in "$@"; do
    if [[ "$prev" == -o ]]; then
        case "$arg" in
        Dir::Etc::SourceParts=*) parts=${arg#*=} ;;
        Dir::Etc::SourceList=*) list=${arg#*=} ;;
        esac
    fi
    prev=$arg
done

mkdir -p "${APT_SELECTED:?}"
: >"$APT_SELECTED/all"
: >"$APT_SELECTED/links"
for file in "$list" "$parts"/*; do
    [[ -f "$file" ]] || continue
    printf '%s\n' "$(readlink -f "$file")" >>"$APT_SELECTED/links"
    printf '# %s\n' "$file" >>"$APT_SELECTED/all"
    cat "$file" >>"$APT_SELECTED/all"
done

if grep -Fq packages.microsoft.com "$APT_SELECTED/all"; then
    echo 'E: The repository https://packages.microsoft.com/ubuntu/26.04/prod resolute InRelease returned HTTP 403' >&2
    exit 100
fi
if [[ ${FAKE_UBUNTU_FAIL:-0} == 1 ]]; then
    echo 'E: The repository http://azure.archive.ubuntu.com/ubuntu resolute InRelease returned HTTP 403' >&2
    exit 100
fi

case " $* " in
# Real apt readback: print the targets the scoped options select, with no
# network access, root or package change.
*' update '*) exec /usr/bin/apt-get update --print-uris "${@:2}" ;;
*' install '*) printf 'Setting up systemd-zram-generator (fixture)\n' ;;
*) exit 2 ;;
esac
EOF
chmod +x "$stub"/*

run_step() { # log selected reached out
    local log=$1 selected=$2 reached=$3 out=$4
    (
        cd "$ROOT_DIR"
        PATH="$stub:$PATH" \
            SNOSI_APT_SOURCE_ROOT="$host_apt" \
            FAKE_UBUNTU_FAIL="${FAKE_UBUNTU_FAIL:-0}" \
            APT_LOG="$log" \
            APT_SELECTED="$selected" \
            ZRAM_REACHED="$reached" \
            bash -eo pipefail "$work/step.sh"
    ) >"$out" 2>&1
}

# 1. Ubuntu sources available, Microsoft fragment answers 403: the scoped
#    step must succeed, install the package, and reach the policy test.
if run_step "$work/apt-fixed.log" "$work/selected-fixed" "$work/reached-fixed" "$work/fixed.out"; then
    pass 'the zram step succeeds when a third-party source would answer 403'
else
    fail 'the zram step succeeds when a third-party source would answer 403'
    sed 's/^/  /' "$work/fixed.out" >&2
fi

if grep -Fq 'update --error-on=any' "$work/apt-fixed.log" 2>/dev/null &&
    grep -Eq 'install -y .*systemd-zram-generator' "$work/apt-fixed.log" 2>/dev/null; then
    pass 'apt refreshed metadata with --error-on=any and installed systemd-zram-generator'
else
    fail 'apt refreshed metadata with --error-on=any and installed systemd-zram-generator'
fi

# Both calls must disable source fragments the same way and name the runner's
# file; a call that keeps the default fragments would re-read Microsoft.
if [[ $(wc -l <"$work/apt-fixed.log" 2>/dev/null || echo 0) -eq 2 ]] &&
    ! grep -Fq 'packages.microsoft.com' "$work/apt-fixed.log" 2>/dev/null &&
    [[ $(grep -Fc 'Dir::Etc::SourceList=/dev/null' "$work/apt-fixed.log" 2>/dev/null || true) -eq 2 ]] &&
    [[ $(grep -Fc 'Dir::Etc::SourceParts=' "$work/apt-fixed.log" 2>/dev/null || true) -eq 2 ]]; then
    pass 'both apt calls disable source fragments and use one scoped source part'
else
    fail 'both apt calls disable source fragments and use one scoped source part'
fi

if [[ $(cat "$work/selected-fixed/links" 2>/dev/null) == "$ubuntu_sources" ]]; then
    pass 'the scope exposes only the runner ubuntu.sources file, unparsed'
else
    fail 'the scope exposes only the runner ubuntu.sources file, unparsed'
fi

if grep -Fq 'Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg' "$work/selected-fixed/all" 2>/dev/null &&
    grep -Fq 'resolute-security' "$work/selected-fixed/all" 2>/dev/null &&
    grep -Fq "mirror+file:$host_apt/apt-mirrors.txt" "$work/selected-fixed/all" 2>/dev/null; then
    pass 'the signed Ubuntu file keeps its security suite and runner mirrorlist'
else
    fail 'the signed Ubuntu file keeps its security suite and runner mirrorlist'
fi

# A real apt readback of the scoped options: the Ubuntu suites and mirrorlist
# indirection, and no Microsoft target.
if grep -Fq 'mirror+file:' "$work/fixed.out" 2>/dev/null &&
    grep -Fq 'resolute-security' "$work/fixed.out" 2>/dev/null &&
    ! grep -Fq 'packages.microsoft.com' "$work/fixed.out" 2>/dev/null; then
    pass 'a real apt readback selects the Ubuntu suites and no Microsoft target'
else
    fail 'a real apt readback selects the Ubuntu suites and no Microsoft target'
    sed 's/^/  /' "$work/fixed.out" >&2
fi

# The helper must not disable apt's unprivileged download user.
sandbox=$(apt-config dump APT::Sandbox::User 2>/dev/null || true)
if ! grep -Fq 'APT::Sandbox::User' "$work/apt-fixed.log" 2>/dev/null &&
    [[ $sandbox == 'APT::Sandbox::User "_apt";' ]]; then
    pass 'apt keeps its default _apt download sandbox'
else
    fail 'apt keeps its default _apt download sandbox'
fi

if [[ -f "$work/reached-fixed" ]]; then
    pass 'the zram policy test is reached after the install'
else
    fail 'the zram policy test is reached after the install'
fi

# 2. The selected Ubuntu source itself fails: the step must fail, and the
#    policy test must not run on a machine without the package.
if FAKE_UBUNTU_FAIL=1 run_step "$work/apt-fail.log" "$work/selected-fail" "$work/reached-fail" "$work/fail.out"; then
    fail 'a failing selected Ubuntu source still fails the zram step'
else
    pass 'a failing selected Ubuntu source still fails the zram step'
fi
if [[ ! -f "$work/reached-fail" ]]; then
    pass 'the policy test does not run after a failed Ubuntu refresh'
else
    fail 'the policy test does not run after a failed Ubuntu refresh'
fi

printf '\n%d checks, %s\n' "$((PASS + FAIL))" "$([ "$FAIL" -eq 0 ] && echo PASS || echo FAIL)"
[ "$FAIL" -eq 0 ]
