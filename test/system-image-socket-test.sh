#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# The socket, the service, the polkit actions and the updex build guard of
# org.frostyard.SystemImage (ADR-0054, docs/specs/system-image-varlink.md).
# Static checks and PATH stubs: no root, network or image build. It does not
# start the socket and does not ask polkit.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
base=$root/mkosi.images/base/mkosi.extra
units=$base/usr/lib/systemd/system
socket=$units/snosi-system-image.socket
service=$units/snosi-system-image@.service
guard=$root/shared/outformat/image/finalize/system-image-server.chroot

failures=0
ok() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s\n' "$1" >&2; failures=$((failures + 1)); }

has() { # file line
    if grep -Fqx -- "$2" "$1"; then ok "${1##*/}: $2"; else fail "${1##*/} must contain: $2"; fi
}
has_no() { # file regex
    if grep -Eq -- "$2" "$1"; then fail "${1##*/} must not match: $2"; else ok "${1##*/} has no $2"; fi
}

# --- units -------------------------------------------------------------------
has "$socket" 'ListenStream=/run/frostyard/org.frostyard.SystemImage'
has "$socket" 'DirectoryMode=0755'
has "$socket" 'SocketMode=0666'
has "$socket" 'Accept=yes'
has "$socket" 'AcceptFileDescriptors=no'
has "$socket" 'MaxConnections=64'
has "$socket" 'MaxConnectionsPerSource=16'
has "$socket" 'ConditionKernelCommandLine=composefs'
has_no "$socket" '^\[Install\]'
has "$service" 'ExecStart=-/usr/bin/updex system-image-server'
has "$service" 'ConditionKernelCommandLine=composefs'
has "$service" 'CollectMode=inactive-or-failed'
# A started run has no deadline, and no sandbox option is tested with bootc.
has_no "$service" '^(RuntimeMaxSec|Protect[A-Za-z]+|Private[A-Za-z]+|ReadWritePaths|NoNewPrivileges)='

link=$units/sockets.target.wants/snosi-system-image.socket
if [[ -L $link && $(readlink "$link") == ../snosi-system-image.socket ]]; then
    ok 'sockets.target pulls in the socket'
else
    fail 'sockets.target.wants must link ../snosi-system-image.socket'
fi

# --- polkit ------------------------------------------------------------------
if python3 - "$base/usr/share/polkit-1/actions/org.frostyard.SystemImage.policy" <<'PY'
import sys
import xml.etree.ElementTree as ET

want = {
    "org.frostyard.SystemImage.upgrade": ["auth_admin", "auth_admin", "auth_admin_keep"],
    "org.frostyard.SystemImage.roll-back": ["auth_admin", "auth_admin", "auth_admin"],
}
got = {}
for action in ET.parse(sys.argv[1]).getroot().iter("action"):
    defaults = [action.findtext(f"defaults/allow_{who}") for who in ("any", "inactive", "active")]
    got[action.get("id")] = defaults
    # org.freedesktop.policykit.imply would let one action allow the other.
    if action.find("annotate") is not None:
        sys.exit(f"{action.get('id')} must have no annotation")
if got != want:
    sys.exit(f"polkit actions are {got}, expected {want}")
PY
then ok 'the two polkit actions have their defaults and imply nothing'; else fail 'polkit actions'; fi

# --- the build guard ---------------------------------------------------------
stub=$(mktemp -d)
trap 'rm -rf "$stub"' EXIT
cat >"$stub/dpkg-query" <<'STUB'
#!/bin/bash
[[ ${!#} == frostyard-updex && -n ${STUB_PACKAGE:-} ]] || exit 1
printf '%s' "$STUB_PACKAGE"
STUB
cat >"$stub/updex" <<'STUB'
#!/bin/bash
[[ $* == "system-image-server --help" && ${STUB_COMMAND:-1} == 1 ]] ||
    { echo "unknown command \"$1\" for \"updex\"" >&2; exit 1; }
STUB
chmod +x "$stub"/*

expect() { # description pass|reject package command(0|1) [text]
    local output result=pass
    output=$(PATH="$stub:$PATH" STUB_PACKAGE=$3 STUB_COMMAND=$4 "$guard" 2>&1) || result=reject
    if [[ $result == "$2" && $output == *"${5:-}"* ]]; then
        ok "guard: $1"
    else
        fail "guard: $1: $result: $output"
    fi
}
expect 'updex 2.8.0 passes' pass 'installed 2.8.0' 1
expect 'a later updex passes' pass 'installed 2.10.0' 1
expect 'updex 2.7.0 is rejected even with the command' reject 'installed 2.7.0' 1 'older than 2.8.0'
expect 'a pre-release is rejected' reject 'installed 2.8.0~rc1' 1 'older than 2.8.0'
expect 'no updex is rejected' reject '' 1 'requires installed frostyard-updex >= 2.8.0'
expect 'a removed updex is rejected' reject 'config-files 2.8.0' 1 'requires installed'
expect 'an updex without the command is rejected' reject 'installed 3.0.0' 0 'no system-image-server command'

for product in floe snow sundog; do
    has "$root/shared/composition/$product/mkosi.conf" \
        'FinalizeScripts=%D/shared/outformat/image/finalize/system-image-server.chroot'
done

if ((failures > 0)); then
    printf 'system-image-socket-test: %d failure(s)\n' "$failures" >&2
    exit 1
fi
echo 'system-image-socket-test: PASSED'
