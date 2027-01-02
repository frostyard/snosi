#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Exercise the FinalizeScript against a fixture tree and check profile wiring.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
guard=shared/outformat/image/finalize/bootc-finalize-durable.finalize
fragment=shared/outformat/image/mkosi.conf
unit_dir=usr/lib/systemd/system
finalize=bootc-finalize-staged.service
hold=bootc-finalize-staged-hold.service
path="$unit_dir/$finalize.d/10-durable.conf"
source="$root/mkosi.images/base/mkosi.extra/$path"
export BUILDROOT
BUILDROOT=$(mktemp -d)
trap 'rm -rf "$BUILDROOT"' EXIT
file="$BUILDROOT/$path"
mkdir -p "$(dirname "$file")"

reject() {
    local output
    if output=$("$root/$guard" 2>&1) || [[ $output != *"$2"* ]]; then
        echo "FAIL: $1 (unexpected guard result: $output)" >&2
        exit 1
    fi
    echo "PASS: $1"
}

hold_file="$BUILDROOT/$unit_dir/$hold"
finalize_file="$BUILDROOT/$unit_dir/$finalize"
printf '[Service]\nType=exec\n' > "$hold_file"
printf '[Unit]\nWants=%s\nAfter=%s\n' "$hold" "$hold" > "$finalize_file"

reject 'missing drop-in fails' "/$path must be"
touch "$file"
reject 'empty drop-in fails' "/$path must be"
rm "$file"
ln -s "$source" "$file"
reject 'symlink to a valid drop-in fails' "/$path must be"
rm "$file"
cp "$source" "$file"
"$root/$guard"

mv "$hold_file" "$hold_file.saved"
reject 'missing hold unit fails' "/$unit_dir/$hold must be"
mv "$hold_file.saved" "$hold_file"

# Leave the real ordering relationship in place. A comment, a similar name,
# and a Wants= outside [Unit] must not count as pulling in the hold.
cat > "$finalize_file" <<UNIT
[Unit]
# Wants=$hold
Wants=not-$hold
After=$hold
[Service]
Wants=$hold
UNIT
reject 'missing hold dependency fails' "/$unit_dir/$finalize must list $hold in [Unit] Wants="

# An exact unit name in a continued Wants= list does count.
cat > "$finalize_file" <<'UNIT'
[Unit]
Wants = another.service \
    bootc-finalize-staged-hold.service
UNIT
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
