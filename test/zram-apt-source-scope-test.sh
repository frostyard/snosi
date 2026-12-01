#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fixture for the zram generator policy step (frostyard/snosi#1400).
#
# The runner also configures packages.microsoft.com, and a 403 there made the
# step's plain `apt-get update` exit 100 before test/zram-policy-test.py ran.
# This test executes the real validate.yml step against a fixture APT source
# tree: Ubuntu archive and security sources are present, and the Microsoft
# source answers 403. It asserts that the scoped install succeeds, that only
# the signed Ubuntu stanzas reach apt, and that the policy test is reached.
# A second run makes the selected Ubuntu source fail, proving setup still
# fails when the sources that remain are broken.
# No root, network, image build or real apt/dpkg.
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

extract_run_step "$VALIDATE" "Test zram generator policy" "$work/step.sh" || {
    echo "not ok - the zram policy step is missing from validate.yml" >&2
    exit 1
}

# Fixture runner APT tree: the Microsoft source would answer 403, and the
# Ubuntu archive plus security sources are signed and available.
host_apt="$work/host-apt"
mkdir -p "$host_apt/sources.list.d"
: >"$host_apt/sources.list"
cat >"$host_apt/sources.list.d/ubuntu.sources" <<'EOF'
Types: deb
URIs: http://azure.archive.ubuntu.com/ubuntu/
Suites: resolute resolute-updates
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://security.ubuntu.com/ubuntu/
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
# which includes the Microsoft source. With it, only the helper's temp tree
# is read. Either way, collect exactly what apt would consult.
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
for file in "$list" "$parts"/*; do
    [[ -f "$file" ]] || continue
    printf '# %s\n' "$file" >>"$APT_SELECTED/all"
    cat "$file" >>"$APT_SELECTED/all"
done

if grep -Fq packages.microsoft.com "$APT_SELECTED/all"; then
    echo 'E: The repository https://packages.microsoft.com/ubuntu/26.04/prod resolute InRelease returned HTTP 403' >&2
    exit 100
fi
if ! grep -Fq security.ubuntu.com "$APT_SELECTED/all"; then
    echo 'E: the selected sources carry no Ubuntu security source' >&2
    exit 100
fi
if [[ ${FAKE_UBUNTU_FAIL:-0} == 1 ]]; then
    echo 'E: The repository http://azure.archive.ubuntu.com/ubuntu resolute InRelease returned HTTP 403' >&2
    exit 100
fi

case " $* " in
*' update '*) printf 'Hit:1 http://azure.archive.ubuntu.com/ubuntu resolute InRelease\n' ;;
*' install '*) printf 'Setting up systemd-zram-generator\n' ;;
esac
exit 0
EOF
chmod +x "$stub"/*

run_step() { # log selected reached
    local log=$1 selected=$2 reached=$3
    (
        cd "$ROOT_DIR"
        PATH="$stub:$PATH" \
            SNOSI_APT_SOURCE_ROOT="$host_apt" \
            FAKE_UBUNTU_FAIL="${FAKE_UBUNTU_FAIL:-0}" \
            APT_LOG="$log" \
            APT_SELECTED="$selected" \
            ZRAM_REACHED="$reached" \
            bash -eo pipefail "$work/step.sh"
    )
}

# 1. Ubuntu sources available, Microsoft source answers 403: the scoped step
#    must succeed, install the package, and reach the policy test.
if run_step "$work/apt-fixed.log" "$work/selected-fixed" "$work/reached-fixed" \
    >"$work/fixed.out" 2>&1; then
    pass 'the zram step succeeds when a third-party source would answer 403'
else
    fail 'the zram step succeeds when a third-party source would answer 403'
    sed 's/^/  /' "$work/fixed.out" >&2
fi

if grep -Fq 'update' "$work/apt-fixed.log" 2>/dev/null &&
    grep -Fq 'install -y' "$work/apt-fixed.log" 2>/dev/null &&
    grep -Fq 'systemd-zram-generator' "$work/apt-fixed.log" 2>/dev/null; then
    pass 'apt refreshed metadata and installed systemd-zram-generator'
else
    fail 'apt refreshed metadata and installed systemd-zram-generator'
fi

if grep -Fq 'security.ubuntu.com' "$work/selected-fixed/all" 2>/dev/null &&
    grep -Fq 'azure.archive.ubuntu.com' "$work/selected-fixed/all" 2>/dev/null &&
    grep -Fq 'Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg' "$work/selected-fixed/all" 2>/dev/null; then
    pass 'the install keeps the signed Ubuntu mirror and security sources'
else
    fail 'the install keeps the signed Ubuntu mirror and security sources'
fi

if ! grep -Fq 'packages.microsoft.com' "$work/selected-fixed/all" 2>/dev/null; then
    pass 'the Microsoft source is excluded from the refresh and the install'
else
    fail 'the Microsoft source is excluded from the refresh and the install'
fi

if [[ -f "$work/reached-fixed" ]]; then
    pass 'the zram policy test is reached after the install'
else
    fail 'the zram policy test is reached after the install'
fi

# 2. The selected Ubuntu source itself fails: the step must fail, and the
#    policy test must not run on a machine without the package.
if FAKE_UBUNTU_FAIL=1 run_step "$work/apt-fail.log" "$work/selected-fail" "$work/reached-fail" \
    >"$work/fail.out" 2>&1; then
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
