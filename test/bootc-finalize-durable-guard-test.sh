#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Exercise the FinalizeScript against a fixture tree and check profile wiring.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
guard=shared/outformat/image/finalize/bootc-finalize-durable.finalize
fragment=shared/outformat/image/mkosi.conf
path=usr/lib/systemd/system/bootc-finalize-staged.service.d/10-durable.conf
source="$root/mkosi.images/base/mkosi.extra/$path"
export BUILDROOT
BUILDROOT=$(mktemp -d)
trap 'rm -rf "$BUILDROOT"' EXIT
file="$BUILDROOT/$path"
mkdir -p "$(dirname "$file")"

reject() {
    local output
    if output=$("$root/$guard" 2>&1) || [[ $output != *"/$path must be"* ]]; then
        echo "FAIL: $1 (unexpected guard result: $output)" >&2
        exit 1
    fi
    echo "PASS: $1"
}

reject 'missing drop-in fails'
touch "$file"
reject 'empty drop-in fails'
rm "$file"
ln -s "$source" "$file"
reject 'symlink to a valid drop-in fails'
rm "$file"
cp "$source" "$file"
"$root/$guard"

# Pin the active directives, not the comments. A presence check in BUILDROOT
# alone would not catch a drop-in committed with ineffective commands.
expected=$(cat <<'DROP_IN'
[Service]
ExecStopPost=-/usr/bin/timeout --signal=KILL 60 /usr/bin/sync --file-system /boot /sysroot
ExecStopPost=-/usr/bin/timeout --signal=KILL 60 /usr/bin/sync /boot
KillMode=process
DROP_IN
)
if [[ $(grep -vE '^[[:space:]]*([#;]|$)' "$source") != "$expected" ]]; then
    echo "FAIL: unexpected directives in $source" >&2
    exit 1
fi

# The shared fragment must run the guard on both suites (no release match).
grep -Fxq "FinalizeScripts=%D/$guard" "$root/$fragment"
if grep -Eq '^[[:space:]]*\[(Match|TriggerMatch)\]' "$root/$fragment"; then
    echo "FAIL: $fragment must not be conditional" >&2
    exit 1
fi
for profile in floe snow snowfield sundog; do
    conf="$root/mkosi.profiles/$profile/mkosi.conf"
    grep -Fxq 'Dependencies=base' "$conf"
    grep -Fxq "Include=%D/$fragment" "$conf"
    echo "PASS: $profile includes base and the guarded image fragment"
done
