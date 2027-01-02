#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
base="$PWD/mkosi.images/base/mkosi.extra/usr"
export WRITER="$base/libexec/snosi-deployments"
unit="$base/lib/systemd/system/snosi-deployments.service"
[[ $(readlink "$base/lib/systemd/system/multi-user.target.wants/snosi-deployments.service") == ../snosi-deployments.service ]]
grep -Fxq 'ExecStart=/usr/libexec/snosi-deployments' "$unit"
grep -Fxq 'ConditionKernelCommandLine=composefs' "$unit"
# The wanted service only gates its start job on exec, not on the writer's exit.
grep -Fxq 'Type=exec' "$unit"
grep -Fxq 'RuntimeMaxSec=15s' "$unit"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export SNOSI_RUN_DIR="$work/run" FIXTURE="$work" PATH="$work/bin:$PATH"
record="$SNOSI_RUN_DIR/deployments"
boot_queued="$SNOSI_RUN_DIR/boot-rollback-queued"
mkdir "$work/bin"
cat >"$work/bin/bootc" <<'STUB'
#!/bin/bash
set -euo pipefail
[[ $* == 'status --format json' ]]
if [[ ${RACE:-} == yes ]]; then
    "$WRITER" --from-status <"$FIXTURE/staged.json"
fi
cat "$FIXTURE/fresh.json"
STUB
chmod +x "$work/bin/bootc"
printf -v booted 'sha256:%064d' 1
printf -v staged 'sha256:%064d' 2
jq -n --arg digest "$booted" '
    {status:{booted:{image:{imageDigest:$digest,version:"20261230100000"}},rollback:null,staged:null}}
' >"$work/fresh.json"
jq --arg digest "$staged" --arg bad_digest "$booted"$'\nunsafe=value' '
    .status += {
        staged:{image:{imageDigest:$digest,version:"20261231100000"},downloadOnly:true},
        rollback:{image:{version:"bad\nrollback_queued=false",imageDigest:$bad_digest}},
        rollbackQueued:true
    }
' "$work/fresh.json" >"$work/staged.json"

umask 077
"$WRITER"
[[ $(stat -c '%a' "$record") == 644 ]]
[[ $(stat -c '%a' "$boot_queued") == 600 ]]
grep -Fxq 'null' "$boot_queued"
[[ $(stat -c '%a' "$SNOSI_RUN_DIR") == 755 ]]
grep -Eq '^read_at=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}\+00:00$' "$record"
diff -u - <(sed '1d' "$record") <<EXPECTED
booted_version=20261230100000
booted_digest=$booted
previous=none
previous_version=
previous_digest=
staged=none
staged_version=
staged_digest=
staged_locked=false
rollback_queued=false
EXPECTED

# A later snapshot replaces the file, sanitizes fields and distinguishes an
# absent previous deployment from one whose metadata is absent or unusable.
exec {old_fd}<"$record"
"$WRITER" --from-status <"$work/staged.json"
grep -Fxq 'previous=none' <&"$old_fd"
exec {old_fd}<&-
diff -u - <(sed '1d' "$record") <<EXPECTED
booted_version=20261230100000
booted_digest=$booted
previous=present
previous_version=
previous_digest=
staged=present
staged_version=20261231100000
staged_digest=$staged
staged_locked=true
rollback_queued=true
EXPECTED
cp "$record" "$work/complete"
if "$WRITER" --from-status <<< '{"status":' >"$work/errors" 2>&1; then
    echo 'not ok - accepted malformed status' >&2; exit 1
fi
cmp "$record" "$work/complete"

# Simulate the stager publishing between the boot reader starting and the
# boot reader completing. The older boot read must not replace the record.
rm "$record" "$boot_queued"
jq '.status.rollbackQueued = false' "$work/fresh.json" >"$work/boot.json"
mv "$work/boot.json" "$work/fresh.json"
RACE=yes "$WRITER"
grep -Fxq 'staged_locked=true' "$record"
grep -Fxq 'rollback_queued=true' "$record"
grep -Fxq 'false' "$boot_queued"

# A boot-time write failure leaves nothing consumable or partially published.
rm "$record" "$boot_queued"
cat >"$work/bin/ln" <<'STUB'
#!/bin/bash
exit 1
STUB
chmod +x "$work/bin/ln"
if "$WRITER" >"$work/errors" 2>&1; then
    echo 'not ok - the failed boot write was reported as success' >&2; exit 1
fi
[[ -z $(ls -A "$SNOSI_RUN_DIR") ]]
echo 'ok - deployment snapshot contract, boot failure and boot/stager ordering'
