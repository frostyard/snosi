#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# After an admin rolls back, do not stage the same digest again automatically.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
base="$repo/mkosi.images/base/mkosi.extra/usr"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin" "$work/tmp"

export FIXTURE_ROOT="$work" FIXTURE_IMAGE=ghcr.io/frostyard/snow:latest
printf -v FIXTURE_PULL_ID '%064d' 1
printf -v FIXTURE_ROLLBACK 'sha256:%064d' 2
printf -v booted 'sha256:%064d' 3
export FIXTURE_PULL_ID FIXTURE_ROLLBACK
jq -n --arg image "$FIXTURE_IMAGE" --arg booted "$booted" --arg rollback "$FIXTURE_ROLLBACK" '
    {spec: {image: {image: $image, transport: "containers-storage"}},
     status: {booted: {image: {imageDigest: $booted}}, staged: null,
              rollback: {image: {imageDigest: $rollback}}, rollbackQueued: false}}
' >"$work/status.json"

cat >"$work/bin/bootc" <<'EOF'
#!/bin/bash
if [[ $* == 'status --format json' ]]; then
    cat "$FIXTURE_ROOT/status.json"
else
    echo "bootc $*" >>"$FIXTURE_ROOT/unexpected"
    exit 1
fi
EOF
cat >"$work/bin/podman" <<'EOF'
#!/bin/bash
case "$1 $2" in
    'image prune') ;;
    'pull --quiet')
        [[ ${*: -1} == "$FIXTURE_IMAGE" ]] || exit 1
        touch "$FIXTURE_ROOT/pulled"
        printf '%s\n' "$FIXTURE_PULL_ID" ;;
    'image inspect')
        [[ $5 == "$FIXTURE_PULL_ID" ]] || exit 1
        case "$4" in
            '{{.Digest}}') printf '%s\n' "$FIXTURE_ROLLBACK" ;;
            *org.opencontainers.image.version*) printf '%s\n' 20261224000000 ;;
            *) exit 1 ;;
        esac ;;
    *) echo "podman $*" >>"$FIXTURE_ROOT/unexpected"; exit 1 ;;
esac
EOF
chmod +x "$work/bin/bootc" "$work/bin/podman"

# shellcheck source=test/lib/bootc-transfer.sh
source "$repo/test/lib/bootc-transfer.sh"
bootc_transfer_fixture "$work/run"

rc=0
PATH="$work/bin:$PATH" TMPDIR="$work/tmp" SNOSI_RUN_DIR="$work/run" \
    SNOSI_TRANSFER_TEST_ROOT="$work/run/transfer-fixture" \
    SNOSI_STAGED_PACKAGES_LIB="$base/lib/snosi/staged-packages.sh" \
    "$base/libexec/bootc-update-stage" >"$work/log" 2>&1 || rc=$?
if [[ $rc -ne 0 || ! -f $work/pulled || -e $work/unexpected || -e $work/run/update-staged ]] ||
    ! grep -Fqx 'outcome=held-rollback' "$work/run/update-check"; then
    echo "not ok - rollback digest must be held without staging or package capture (exit $rc)" >&2
    cat "$work/log" >&2
    if [[ -f $work/unexpected ]]; then cat "$work/unexpected" >&2; fi
    exit 1
fi
echo 'ok - rollback digest is held without staging or package capture'
