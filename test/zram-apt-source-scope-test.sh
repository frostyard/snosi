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
# each call keeps apt's default `_apt` sandbox under the options the helper
# actually passed, and that the policy test is reached. Later runs make the
# selected Ubuntu source fail, then an update alone fail, then an install
# alone fail (frostyard/snosi#1405): each must stop the step, and the two
# failure modes must stay independent. No root, network, image build or real
# package installation.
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
# Keep each argument as its own record, so the checks read the real argv
# boundaries instead of a flattened line.
mkdir -p "${APT_ARGV_DIR:?}"
printf '%s\0' "$@" >"$APT_ARGV_DIR/$(wc -l <"${APT_LOG:?}").argv"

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
*' update '*)
    if [[ ${FAKE_APT_UPDATE_FAIL:-0} == 1 ]]; then
        echo 'E: Failed to fetch the scoped Ubuntu InRelease (fixture update failure)' >&2
        exit 100
    fi
    exec /usr/bin/apt-get update --print-uris "${@:2}" ;;
*' install '*)
    if [[ ${FAKE_APT_INSTALL_FAIL:-0} == 1 ]]; then
        echo 'E: Failed to fetch the package archive (fixture install failure)' >&2
        exit 100
    fi
    printf 'Setting up systemd-zram-generator (fixture)\n' ;;
*) exit 2 ;;
esac
EOF
chmod +x "$stub"/*

run_step() { # log selected reached out
    local log=$1 selected=$2 reached=$3 out=$4
    local argv_dir="${log%.log}.argv"
    mkdir -p "$argv_dir"
    (
        cd "$ROOT_DIR"
        PATH="$stub:$PATH" \
            SNOSI_APT_SOURCE_ROOT="$host_apt" \
            FAKE_UBUNTU_FAIL="${FAKE_UBUNTU_FAIL:-0}" \
            FAKE_APT_UPDATE_FAIL="${FAKE_APT_UPDATE_FAIL:-0}" \
            FAKE_APT_INSTALL_FAIL="${FAKE_APT_INSTALL_FAIL:-0}" \
            APT_LOG="$log" \
            APT_ARGV_DIR="$argv_dir" \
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

# Each call keeps apt's unprivileged download user, and its argv is exactly
# the supported shape: the verb, its own flag, then the two -o pairs the
# helper documents, with the packages last. An attached -o, --option, -c, an
# extra option or an APT::Sandbox::User of any case fails here, so a spelling
# the helper might silently stop passing cannot hide. The readback runs the
# real apt-config on the captured pairs, offline; apt-config accepts the
# helper's already-removed source-parts path, so no path is substituted.
# The exact-shape pin is deliberate: when the helper legitimately gains a new
# argument, this fixture's expectations must be updated in the same change,
# not relaxed to let the new argv through. The capture is NUL-delimited (the
# stub writes each argument with printf '%s\0'), read back with the Bash
# 4.4+ mapfile -d '' below, so an argument containing spaces or newlines
# stays exactly one token within the .argv file.
argv_ok() { # argv file, verb
    local -a a=()
    mapfile -d '' -t a <"$1"
    local verb=$2 i=1 token
    [[ ${a[0]:-} == "$verb" ]] || return 1
    if [[ $verb == update ]]; then
        [[ ${a[i]:-} == --error-on=any ]] || return 1
    else
        [[ ${a[i]:-} == -y ]] || return 1
    fi
    i=$((i + 1))
    [[ ${a[i]:-} == -o && ${a[i + 1]:-} == Dir::Etc::SourceList=/dev/null ]] || return 1
    [[ ${a[i + 2]:-} == -o && ${a[i + 3]:-} == Dir::Etc::SourceParts=*/sources.list.d ]] || return 1
    i=$((i + 4))
    if [[ $verb == install ]]; then
        # This step installs one package: any other argument after the scoped
        # pairs (another -o, -cFILE, a flag, a second package) fails here.
        ((i + 1 == ${#a[@]})) || return 1
        [[ ${a[i]} == systemd-zram-generator ]] || return 1
    else
        ((i == ${#a[@]})) || return 1
    fi
    for token in "${a[@]}"; do
        [[ $token == --option* || $token == -c || $token == -o?* ]] && return 1
        [[ ${token,,} == *apt::sandbox::user* ]] && return 1
    done
    return 0
}
# sandbox_of is the offline readback half of the assertion below: it feeds
# the two validated -o pairs to the real apt-config against this machine's
# local APT configuration, which shows the scoped options keep the default
# APT::Sandbox::User "_apt" in the config readback. Keep it distinct from
# the stub's other two paths: its update branch runs a real print-only
# `apt-get update --print-uris` (no download, no root, no package change),
# and only its install branch is simulated. This local readback cannot
# establish the GitHub runner's effective runtime sandbox state; the claim
# stops at "the options apt was given resolve the sandbox user as
# apt-config sees them here".
sandbox_of() { # argv file: the two pairs argv_ok validated, and no other
    local -a a=()
    mapfile -d '' -t a <"$1"
    apt-config -o "${a[3]}" -o "${a[5]}" dump APT::Sandbox::User 2>/dev/null
}
if [[ -f "$work/apt-fixed.argv/1.argv" && -f "$work/apt-fixed.argv/2.argv" ]] &&
    argv_ok "$work/apt-fixed.argv/1.argv" update &&
    argv_ok "$work/apt-fixed.argv/2.argv" install &&
    [[ $(sandbox_of "$work/apt-fixed.argv/1.argv") == 'APT::Sandbox::User "_apt";' ]] &&
    [[ $(sandbox_of "$work/apt-fixed.argv/2.argv") == 'APT::Sandbox::User "_apt";' ]]; then
    pass 'both apt calls pass only the supported scoped options and keep the _apt sandbox'
else
    fail 'both apt calls pass only the supported scoped options and keep the _apt sandbox'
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

# 3. The refresh alone fails: the step must fail before install runs, and the
#    policy test must not run. A helper that masked the update error with
#    `|| true` would still install and reach the test.
if FAKE_APT_UPDATE_FAIL=1 FAKE_APT_INSTALL_FAIL=0 run_step "$work/apt-update-fail.log" "$work/selected-update-fail" "$work/reached-update-fail" "$work/update-fail.out"; then
    fail 'an update-only failure fails the zram step'
else
    pass 'an update-only failure fails the zram step'
fi
if [[ $(wc -l <"$work/apt-update-fail.log" 2>/dev/null || echo 0) -eq 1 ]] &&
    grep -Eq '^update ' "$work/apt-update-fail.log" 2>/dev/null &&
    ! grep -Eq '^install ' "$work/apt-update-fail.log" 2>/dev/null; then
    pass 'the update failure stops the step before the install'
else
    fail 'the update failure stops the step before the install'
    sed 's/^/  /' "$work/apt-update-fail.log" >&2 2>/dev/null || true
fi
if grep -Fq 'fixture update failure' "$work/update-fail.out" 2>/dev/null; then
    pass 'the update-only run carries the injected update failure'
else
    fail 'the update-only run carries the injected update failure'
    sed 's/^/  /' "$work/update-fail.out" >&2 2>/dev/null || true
fi
if [[ ! -f "$work/reached-update-fail" ]]; then
    pass 'the policy test does not run after an update-only failure'
else
    fail 'the policy test does not run after an update-only failure'
fi

# 4. The install alone fails, after a successful refresh: the step must fail
#    and the policy test must not run. A helper that masked the install error
#    would reach the test on a machine without the package.
if FAKE_APT_INSTALL_FAIL=1 FAKE_APT_UPDATE_FAIL=0 run_step "$work/apt-install-fail.log" "$work/selected-install-fail" "$work/reached-install-fail" "$work/install-fail.out"; then
    fail 'an install-only failure fails the zram step'
else
    pass 'an install-only failure fails the zram step'
fi
if [[ $(wc -l <"$work/apt-install-fail.log" 2>/dev/null || echo 0) -eq 2 ]] &&
    grep -Eq '^update ' <<<"$(sed -n 1p "$work/apt-install-fail.log")" &&
    grep -Eq '^install ' <<<"$(sed -n 2p "$work/apt-install-fail.log")"; then
    pass 'the install failure comes after the refresh succeeded'
else
    fail 'the install failure comes after the refresh succeeded'
    sed 's/^/  /' "$work/apt-install-fail.log" >&2 2>/dev/null || true
fi
if grep -Fq 'fixture install failure' "$work/install-fail.out" 2>/dev/null; then
    pass 'the install-only run carries the injected install failure'
else
    fail 'the install-only run carries the injected install failure'
    sed 's/^/  /' "$work/install-fail.out" >&2 2>/dev/null || true
fi
if [[ ! -f "$work/reached-install-fail" ]]; then
    pass 'the policy test does not run after an install-only failure'
else
    fail 'the policy test does not run after an install-only failure'
fi

printf '\n%d checks, %s\n' "$((PASS + FAIL))" "$([ "$FAIL" -eq 0 ] && echo PASS || echo FAIL)"
[ "$FAIL" -eq 0 ]
