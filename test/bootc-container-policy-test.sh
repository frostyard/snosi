#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Verify the secure bootc OCI signature policy contract.
# shellcheck disable=SC2016 # The checks below intentionally match literal shell source.
set -euo pipefail

PROJECT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=test/lib/bootc-transfer.sh
source "$PROJECT_ROOT/test/lib/bootc-transfer.sh"
POLICY="$PROJECT_ROOT/shared/bootc-secure/tree/etc/containers/policy.json"
# The strict signature policy the stager enforces, in immutable /usr (ADR-0025).
UPDATE_POLICY="$PROJECT_ROOT/shared/bootc-secure/tree/usr/lib/snosi/containers/bootc-policy.json"
BOOTC_POLICY_PATH=/usr/lib/snosi/containers/bootc-policy.json
SECURE_CONFIG="$PROJECT_ROOT/shared/bootc-secure/mkosi.conf"
REGISTRIES_CONFIG="$PROJECT_ROOT/shared/bootc-secure/tree/etc/containers/registries.d/frostyard.yaml"
USER_POLICY="$PROJECT_ROOT/shared/bootc-secure/tree/usr/share/snosi/containers/user-policy.json"
VM_LIB="$PROJECT_ROOT/test/lib/vm.sh"
UPDATER="$PROJECT_ROOT/mkosi.images/base/mkosi.extra/usr/libexec/bootc-update-stage"
UPDATER_UNIT="$PROJECT_ROOT/mkosi.images/base/mkosi.extra/usr/lib/systemd/system/bootc-update-stage.service"
SECURE_IMAGES=(floe snow snowfield sundog)

failures=0

pass() {
    printf 'ok - %s\n' "$1"
}

fail() {
    printf 'not ok - %s\n' "$1" >&2
    failures=$((failures + 1))
}

require_file() {
    local path=$1 description=$2
    if [[ -f "$path" ]]; then
        pass "$description"
    else
        fail "$description ($path is missing)"
    fi
}

require_file "$POLICY" "secure bootc policy is shipped"
require_file "$UPDATE_POLICY" "strict bootc update policy is shipped in /usr"
require_file "$PROJECT_ROOT/cosign.pub" "committed Cosign public key exists"
require_file "$USER_POLICY" "permissive workaround policy is shipped"

# verify_strict_policy FILE LABEL -- the strict update-policy contract. The
# same assertions run against the /usr update policy, which the stager
# enforces at pull time, so relaxing the system default cannot relax them.
verify_strict_policy() { # file label
    local file=$1 label=$2 image scope transport
    local -a expected_scopes=()

    if jq -e '.default == [{"type":"reject"}]' "$file" >/dev/null; then
        pass "$label rejects unlisted images"
    else
        fail "$label rejects unlisted images"
    fi

    for image in "${SECURE_IMAGES[@]}"; do
        scope="ghcr.io/frostyard/$image"
        if jq -e --arg scope "$scope" '
            .transports.docker[$scope] == [{
                "type": "sigstoreSigned",
                "keyPath": "/usr/lib/snosi/cosign.pub",
                "signedIdentity": {"type": "matchRepository"}
            }]
        ' "$file" >/dev/null; then
            pass "$label accepts valid $scope signatures"
        else
            fail "$label accepts valid $scope signatures"
        fi
    done

    if jq -e '.transports["containers-storage"][""] == [{"type":"insecureAcceptAnything"}]' "$file" >/dev/null; then
        pass "$label accepts previously policy-verified local storage images"
    else
        fail "$label accepts previously policy-verified local storage images"
    fi

    for image in "${SECURE_IMAGES[@]}"; do
        scope="ghcr.io/frostyard/${image}-wrong-repository"
        if jq -e --arg scope "$scope" '.transports.docker[$scope] == null' "$file" >/dev/null; then
            pass "$label rejects wrong repository $scope"
        else
            fail "$label rejects wrong repository $scope"
        fi
    done

    for image in "${SECURE_IMAGES[@]}"; do
        expected_scopes+=("ghcr.io/frostyard/$image")
    done
    if jq -e --args '(.transports.docker | keys) == $ARGS.positional' \
            "${expected_scopes[@]}" <"$file" >/dev/null; then
        pass "$label trusts only the supported exact GHCR repositories"
    else
        fail "$label trusts only the supported exact GHCR repositories"
    fi

    for transport in tarball docker-archive oci-archive dir oci; do
        if jq -e --arg t "$transport" '.transports[$t][""] == [{"type":"insecureAcceptAnything"}]' "$file" >/dev/null; then
            pass "$label accepts local $transport images"
        else
            fail "$label accepts local $transport images"
        fi
    done

    if jq -e '[.transports.docker[][] | select(.type != "sigstoreSigned")] | length == 0' "$file" >/dev/null; then
        pass "$label keeps every docker scope sigstoreSigned"
    else
        fail "$label keeps every docker scope sigstoreSigned"
    fi
    if jq -e '.transports.docker[""] == null' "$file" >/dev/null; then
        pass "$label has no catch-all docker scope"
    else
        fail "$label has no catch-all docker scope"
    fi
}

if [[ -f "$POLICY" && -f "$UPDATE_POLICY" ]] && command -v jq >/dev/null; then
    # The strict contract first, against the policy that gates updates.
    verify_strict_policy "$UPDATE_POLICY" "update policy"

    # Then the system policy. Its default now accepts ordinary workload
    # images (ADR-0025), so the checks that remain are the ones that keep the
    # four Frostyard product repositories signature-checked.
    if jq -e '.default == [{"type":"insecureAcceptAnything"}]' "$POLICY" >/dev/null; then
        pass "the system default accepts workload images"
    else
        fail "the system default accepts workload images"
    fi

    for image in "${SECURE_IMAGES[@]}"; do
        scope="ghcr.io/frostyard/$image"
        if jq -e --arg scope "$scope" '
            .transports.docker[$scope] == [{
                "type": "sigstoreSigned",
                "keyPath": "/usr/lib/snosi/cosign.pub",
                "signedIdentity": {"type": "matchRepository"}
            }]
        ' "$POLICY" >/dev/null; then
            pass "valid $scope signatures are accepted"
        else
            fail "valid $scope signatures are accepted"
        fi
    done

    # LOCAL file transports are accepted so an operator can actually do image
    # work on an installed system -- podman load/import, dir:/oci: layouts.
    # The bytes are already on the machine and under their control; the trust
    # boundary this policy exists to enforce is the REGISTRY one.
    #
    # Blocking them was also inconsistent rather than strict: `podman build`
    # FROM scratch consults no transport, so arbitrary local images were always
    # constructible. The prohibition cost usability and bought nothing.
    if jq -e '.transports["containers-storage"][""] == [{"type":"insecureAcceptAnything"}]' "$POLICY" >/dev/null; then
        pass "previously policy-verified local storage images are accepted"
    else
        fail "previously policy-verified local storage images are accepted"
    fi
    for transport in tarball docker-archive oci-archive dir oci; do
        if jq -e --arg t "$transport" '.transports[$t][""] == [{"type":"insecureAcceptAnything"}]' "$POLICY" >/dev/null; then
            pass "local $transport images are accepted"
        else
            fail "local $transport images are accepted"
        fi
    done

    # The half that must NOT move. The permissive default must never turn into
    # an unsigned Frostyard pull: `docker` keeps exactly the supported
    # sigstoreSigned scopes.
    if jq -e '[.transports.docker[][] | select(.type != "sigstoreSigned")] | length == 0' "$POLICY" >/dev/null; then
        pass "every docker scope is still sigstoreSigned"
    else
        fail "every docker scope is still sigstoreSigned"
    fi
    if jq -e '.transports.docker[""] == null' "$POLICY" >/dev/null; then
        pass "no catch-all docker scope was introduced"
    else
        fail "no catch-all docker scope was introduced"
    fi

    # The two files differ only in their default. Anything else drift means the
    # stager and the system disagree about what a signed Frostyard image is.
    if jq -e --slurpfile other "$UPDATE_POLICY" \
            '.transports.docker == $other[0].transports.docker' "$POLICY" >/dev/null; then
        pass "the system policy trusts exactly the docker scopes the update policy trusts"
    else
        fail "the system policy trusts exactly the docker scopes the update policy trusts"
    fi
    if jq -e --slurpfile other "$UPDATE_POLICY" \
            '.transports == $other[0].transports' "$POLICY" >/dev/null; then
        pass "both policies accept the same transports"
    else
        fail "both policies accept the same transports"
    fi
else
    fail "policy is valid JSON (jq and both policies are required)"
fi

if [[ -f "$USER_POLICY" ]] && jq -e '
    . == {"default": [{"type": "insecureAcceptAnything"}]}
' "$USER_POLICY" >/dev/null; then
    pass "workaround policy accepts arbitrary workload images"
else
    fail "workaround policy accepts arbitrary workload images"
fi

if grep -Fqx 'ExtraTrees=%D/cosign.pub:/usr/lib/snosi/cosign.pub' "$SECURE_CONFIG"; then
    pass "secure image ships the committed Cosign key"
else
    fail "secure image ships the committed Cosign key"
fi

if [[ -f "$REGISTRIES_CONFIG" ]] && grep -Fqx '    use-sigstore-attachments: true' "$REGISTRIES_CONFIG"; then
    pass "Cosign signature attachments are enabled for GHCR"
else
    fail "Cosign signature attachments are enabled for GHCR"
fi

verify_vm_registry_policy() {
    local expected
    expected=$(mktemp)
    # shellcheck source=test/lib/vm.sh
    source "$VM_LIB"
    create_registry_policy
    # The VM fixture reads the strict update policy, so a relaxed system
    # default can never widen the policy the install lane proves against.
    jq --arg key "$PROJECT_ROOT/cosign.pub" '
        .transports.docker |= with_entries(.value |= map(.keyPath = $key))
    ' "$UPDATE_POLICY" >"$expected"
    if cmp -s "$expected" "$IMAGE_POLICY"; then
        pass "VM registry policy derives from the strict update policy"
    else
        fail "VM registry policy derives from the strict update policy"
    fi
    rm -f "$expected"
    rm -rf "$IMAGE_POLICY_HOME"
    IMAGE_POLICY=""
    IMAGE_POLICY_HOME=""
}
verify_vm_registry_policy

if grep -Fqx 'IMAGE_IS_FIXTURE="${IMAGE_IS_FIXTURE:-0}"' "$VM_LIB" && \
        grep -Fqx '        IMAGE_IS_FIXTURE=0' "$VM_LIB" && \
        grep -Fqx '        IMAGE_IS_FIXTURE=1' "$VM_LIB" && \
        grep -Fqx '    if [[ "$IMAGE_IS_FIXTURE" == "1" ]]; then' "$VM_LIB"; then
    pass "only local fixtures receive the isolated permissive policy"
else
    fail "only local fixtures receive the isolated permissive policy"
fi

if grep -Fq -- '--skip-fetch-check' "$VM_LIB"; then
    fail "secure install path does not skip fetch verification"
else
    pass "secure install path does not skip fetch verification"
fi

if grep -Fq 'podman pull --policy' "$VM_LIB"; then
    fail "registry test pulls use Podman's configured policy path"
else
    pass "registry test pulls use Podman's configured policy path"
fi

if grep -Fqx '        podman_env=(HOME="$IMAGE_POLICY_HOME")' "$VM_LIB" && \
        grep -Fq 'env "${podman_env[@]}" podman run' "$VM_LIB"; then
    pass "registry install uses the storage that enforced its policy"
else
    fail "registry install uses the storage that enforced its policy"
fi

if grep -Fqx 'RUN_DIR=${SNOSI_RUN_DIR:-/run/snosi}' "$UPDATER"; then
    pass "updater exposes isolated runtime state for behavioral tests"
else
    fail "updater exposes isolated runtime state for behavioral tests"
fi

# The stager's own pull is the gate that stages updates, so its policy path is
# a literal in immutable /usr with no environment override (ADR-0025).
policy_declarations=$(grep -Fxc "readonly BOOTC_POLICY=$BOOTC_POLICY_PATH" "$UPDATER" || true)
if [[ $policy_declarations == 1 ]]; then
    pass "updater pins the strict update policy path in immutable /usr"
else
    fail "updater pins the strict update policy path in immutable /usr (found ${policy_declarations} declarations)"
fi

mapfile -t updater_pull_lines < <(
    grep -E '(^|[^[:alnum:]_])transfer_pull ' "$UPDATER" |
        grep -vE '^[[:space:]]*#' | grep -vE '^[[:space:]]*echo '
)
if (( ${#updater_pull_lines[@]} > 0 )); then
    strict_pulls=0
    for updater_line in "${updater_pull_lines[@]}"; do
        [[ $updater_line == *'transfer_pull "$BOOTC_POLICY"'* ]] && strict_pulls=$((strict_pulls + 1))
    done
    if (( strict_pulls == ${#updater_pull_lines[@]} )); then
        pass "every updater pull names the strict update policy"
    else
        fail "every updater pull names the strict update policy"
    fi
else
    fail "every updater pull names the strict update policy (no podman pull found)"
fi

if grep -Fq -- '--policy' "$UPDATER"; then
    fail "updater never uses the pull policy override"
else
    pass "updater never uses the pull policy override"
fi
if grep -Fq 'POLICY:-' "$UPDATER"; then
    fail "updater allows no environment override of its policy path"
else
    pass "updater allows no environment override of its policy path"
fi
if [[ -f "$UPDATER_UNIT" ]] && ! grep -q '^Environment' "$UPDATER_UNIT"; then
    pass "base updater unit sets no environment for the stager"
else
    fail "base updater unit sets no environment for the stager"
fi

for unit in "$UPDATER_UNIT" "${UPDATER_UNIT%/*}/snosi-system-image@.service"; do
    if grep -Fqx 'KillMode=control-group' "$unit" &&
            grep -Fqx 'TimeoutStopSec=90s' "$unit" &&
            grep -Fqx 'RequiresMountsFor=/var/lib' "$unit" &&
            ! grep -q '^ExecStop=' "$unit"; then
        pass "${unit##*/} delivers TERM to the transfer and keeps /var mounted during writeback"
    else
        fail "${unit##*/} does not preserve the transfer's shutdown contract"
    fi
done

# The run lock must come first: it has to be held before the EXIT trap and
# before the first `bootc status`, or two runs can still interleave.
lock_line=$(grep -n 'flock -n "\$lock_fd"' "$UPDATER" | head -1 | cut -d: -f1 || true)
trap_line=$(grep -n '^trap ' "$UPDATER" | head -1 | cut -d: -f1 || true)
first_status_line=$(grep -n 'bootc status --format json' "$UPDATER" | head -1 | cut -d: -f1 || true)
if [[ -n $lock_line && -n $trap_line && -n $first_status_line ]] && \
        (( lock_line < trap_line && lock_line < first_status_line )) && \
        grep -Fq 'exec {lock_fd}>"$transfer_lock_dir/update-stage.lock"' "$UPDATER"; then
    pass "updater takes its run lock before the trap and the first bootc status"
else
    fail "updater takes its run lock before the trap and the first bootc status (lock=${lock_line:-none} trap=${trap_line:-none} status=${first_status_line:-none})"
fi

run_updater_fixture() { # staged digest, initial lock flag, post-pull lock flag, expected notice, description
    local staged=$1 initial=$2 after=$3 announce=$4 description=$5 work status after_status='' rc
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    mkdir "$work/bin" "$work/run"
    cat >"$work/bin/bootc" <<'EOF'
#!/bin/bash
if [[ $1 != status ]]; then
    touch "$SNOSI_RUN_DIR/unexpected-bootc-command"
    exit 1
fi
if [[ -e $SNOSI_RUN_DIR/pull-failed ]]; then
    [[ -n $BOOTC_STATUS_AFTER ]] || exit 1
    printf '%s\n' "$BOOTC_STATUS_AFTER"
else
    printf '%s\n' "$BOOTC_STATUS"
fi
EOF
    cat >"$work/bin/podman" <<'EOF'
#!/bin/bash
[[ $1 == image ]] && exit 0
[[ $1 == pull ]] || exit 1
touch "$SNOSI_RUN_DIR/pull-failed"
echo 'Source image rejected: A signature was required, but no signature exists' >&2
exit 1
EOF
    chmod +x "$work/bin/bootc" "$work/bin/podman"
    status=$(jq -nc --arg staged "$staged" --argjson locked "$initial" '
        {spec: {image: {image: "ghcr.io/frostyard/floe:latest", transport: "containers-storage"}},
         status: {booted: {image: {imageDigest: "sha256:booted"}},
                  staged: (if $staged == "" then {} else {image: {imageDigest: $staged}} end),
                  rollback: {image: {}}}}
        | if $staged != "" and $locked != null then .status.staged.downloadOnly = $locked else . end')
    case $after in
        same) after_status=$status ;;
        unavailable) ;;
        *) after_status=$(jq --argjson locked "$after" '.status.staged.downloadOnly = $locked' <<<"$status") ;;
    esac
    printf 'stale=yes\n' >"$work/run/update-staged"
    set +e
    bootc_transfer_fixture "$work/run"
    PATH="$work/bin:$PATH" BOOTC_STATUS="$status" BOOTC_STATUS_AFTER="$after_status" \
        SNOSI_RUN_DIR="$work/run" SNOSI_TRANSFER_TEST_ROOT="$work/run/transfer-fixture" "$UPDATER" >"$work/output" 2>&1
    rc=$?
    set -e
    if [[ $rc -eq 0 || ! -e $work/run/pull-failed || -e $work/run/unexpected-bootc-command ]] ||
            ! grep -Fqx 'outcome=failed' "$work/run/update-check"; then
        fail "$description: expected a failed pull without a bootc mutation (rc=$rc; output: $(<"$work/output"))"
        return
    fi
    if [[ $announce == yes ]] && grep -Fqx "digest=$staged" "$work/run/update-staged"; then
        pass "$description"
    elif [[ $announce == no && ! -e $work/run/update-staged ]]; then
        pass "$description"
    else
        fail "$description"
    fi
}
run_updater_fixture sha256:already-staged false same yes 'updater reasserts real staged deployment after pull failure'
run_updater_fixture sha256:already-staged false true no 'updater clears stale semaphore for a now locked deployment after pull failure'
run_updater_fixture sha256:already-staged false unavailable yes 'updater reasserts a last known unlocked deployment when status is unavailable'
run_updater_fixture sha256:already-staged true unavailable no 'updater clears stale semaphore for a last known locked deployment when status is unavailable'
run_updater_fixture sha256:already-staged null unavailable no 'updater clears stale semaphore when the last known lock state is unknown'
run_updater_fixture '' false same no 'updater clears stale semaphore without staged deployment'

# A failed run adds exactly one error_class line to update-check (snosi-health
# S2, ADR-0029). The class comes from the stderr of podman or bootc, which is
# still re-emitted to the journal; the error text never reaches the file.
run_error_class_fixture() { # expected-class failing-step stderr-text
    local expected=$1 step=$2 text=$3 work status rc keys flag=false
    [[ $step != status ]] || flag=
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    mkdir "$work/bin" "$work/run"
    cat >"$work/bin/bootc" <<'STUB'
#!/bin/bash
if [[ $1 == status ]]; then
    if [[ $FAIL_STEP == status ]]; then
        printf '%s\n' "$FAIL_TEXT" >&2
        exit 1
    fi
    printf '%s\n' "$BOOTC_STATUS"
fi
STUB
    cat >"$work/bin/podman" <<'STUB'
#!/bin/bash
[[ $1 == image ]] && exit 0
printf '%s\n' "$FAIL_TEXT" >&2
exit 1
STUB
    chmod +x "$work/bin/bootc" "$work/bin/podman"
    status=$(jq -nc '{spec:{image:{image:"ghcr.io/frostyard/floe:latest",transport:"containers-storage"}},status:{booted:{image:{imageDigest:"sha256:booted"}},staged:{},rollback:{image:{}}}}')
    set +e
    bootc_transfer_fixture "$work/run"
    PATH="$work/bin:$PATH" BOOTC_STATUS="$status" FAIL_STEP="$step" FAIL_TEXT="$text" \
        SNOSI_RUN_DIR="$work/run" SNOSI_TRANSFER_TEST_ROOT="$work/run/transfer-fixture" "$UPDATER" >"$work/output" 2>&1
    rc=$?
    set -e
    keys=$(sed 's/=.*//' "$work/run/update-check" 2>/dev/null | tr '\n' ' ')
    if [[ $rc -ne 0 ]] && grep -Fqx 'outcome=failed' "$work/run/update-check" &&
            [[ $(grep -c '^error_class=' "$work/run/update-check") == 1 ]] &&
            grep -Fqx "error_class=$expected" "$work/run/update-check" &&
            [[ $keys == 'outcome checked_at image running_version remote_version rollback_version staged_version staged_locked rollback_queued error_class ' ]] &&
            grep -Fqx 'rollback_version=' "$work/run/update-check" &&
            grep -Fqx 'staged_version=' "$work/run/update-check" &&
            grep -Fqx "staged_locked=$flag" "$work/run/update-check" &&
            grep -Fqx "rollback_queued=$flag" "$work/run/update-check" &&
            ! grep -Fq '[snosi-result=' "$work/output" &&
            ! grep -Fq -- "$text" "$work/run/update-check" &&
            grep -Fq -- "$text" "$work/output"; then
        pass "a failed stage records error_class=$expected without the error text"
    else
        fail "a failed stage records error_class=$expected without the error text (rc=$rc keys='$keys'; check: $(tr '\n' '|' <"$work/run/update-check" 2>/dev/null); output: $(<"$work/output"))"
    fi
}
run_error_class_fixture disk_space pull 'Error: writing blob: storing blob to file "/var/tmp/storage1": write /var/tmp/storage1: no space left on device'
run_error_class_fixture signature pull 'Error: Source image rejected: A signature was required, but no signature exists'
run_error_class_fixture network pull 'Error: initializing source docker://ghcr.io/frostyard/floe:latest: pinging container registry ghcr.io: Get "https://ghcr.io/v2/": dial tcp: lookup ghcr.io on 127.0.0.53:53: no such host'
run_error_class_fixture network pull 'Error: copying system image from manifest list: read tcp 10.0.2.15:41234->140.82.112.34:443: read: connection reset by peer'
# A network failure while fetching signatures is network, not signature.
run_error_class_fixture network pull 'Error: copying system image: reading signatures: Get "https://ghcr.io/v2/frostyard/floe/manifests/sha256-0123.sig": dial tcp: lookup ghcr.io on 127.0.0.53:53: no such host'
# An explicit policy rejection is signature, even with network words in it.
run_error_class_fixture signature pull 'Error: Source image rejected: Signature for identity ghcr.io/frostyard/floe is not accepted: x509: certificate signed by unknown authority'
run_error_class_fixture registry pull 'Error: initializing source docker://ghcr.io/frostyard/floe:latest: reading manifest latest in ghcr.io/frostyard/floe: manifest unknown'
run_error_class_fixture registry pull 'Error: reading blob sha256:0123: fetching blob: received unexpected HTTP status: 503 Service Unavailable'
run_error_class_fixture registry pull 'Error: initializing source docker://ghcr.io/frostyard/floe:latest: reading manifest latest in ghcr.io/frostyard/floe: toomanyrequests: retry-after: 0'
run_error_class_fixture lock status 'error: Acquiring sysroot lock: Locking: Resource temporarily unavailable'
run_error_class_fixture other pull 'Error: something unexpected happened'

# make_stager_fixture DIR -- stub binaries for one stager run.
#
# The podman stub records the full argument list of every call in
# DIR/state/podman-calls (the policy assertions read it), answers `pull` with
# $PULLED_CONFIG_ID, and tells an inspect by image ID from an inspect by tag
# name: an inspect of $PULLED_CONFIG_ID prints the pulled ID; an inspect of any
# other reference prints DIR/state/tag-id when a test wrote one, else the
# pulled ID.
#
# The bootc stub records every call in DIR/state/bootc-calls and models the
# two-phase stage of bootc 1.17.1:
#   * a `status` read before any staging prints $BOOTC_STATUS_BEFORE;
#   * after a `--download-only` call it prints $BOOTC_STATUS_LOCKED;
#   * after a `--from-downloaded` call it prints $BOOTC_STATUS_UNLOCKED.
# The staging subcommand (upgrade or switch) goes to DIR/state/operation, and
# only a call that carries `--download-only` sets it, so the unlock call is
# never mistaken for a stage.
make_stager_fixture() { # dir
    local dir=$1
    mkdir -p "$dir/bin" "$dir/run" "$dir/state"
    cat >"$dir/bin/bootc" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$FIXTURE_STATE/bootc-calls"
case $1 in
status)
    if grep -qF -- '--from-downloaded' "$FIXTURE_STATE/bootc-calls"; then
        if [[ ${FAIL_STATUS_AFTER_UNLOCK:-} == yes ]]; then
            echo 'bootc status unavailable after unlock' >&2
            exit 1
        fi
        printf '%s\n' "$BOOTC_STATUS_UNLOCKED"
    elif grep -qF -- '--download-only' "$FIXTURE_STATE/bootc-calls"; then
        printf '%s\n' "$BOOTC_STATUS_LOCKED"
    else
        if [[ -f $FIXTURE_STATE/rollback-queued ]]; then
            printf '%s\n' "$BOOTC_STATUS_QUEUED"
        else
            printf '%s\n' "$BOOTC_STATUS_BEFORE"
        fi
    fi
    ;;
upgrade|switch)
    case " $* " in
    *' --download-only '*)
        [[ ${CONTAINERS_STORAGE_CONF:-} == "$SNOSI_TRANSFER_TEST_ROOT/config/bootc-transfer-storage.conf" ]] || exit 99
        printf '%s\n' "$1" >"$FIXTURE_STATE/operation"
        if [[ ${TERM_AT:-} == stage ]]; then
            kill -TERM "$STAGER_PID"
        fi
        if [[ -n ${BOOTC_STAGE_ERROR:-} ]]; then
            printf '%s\n' "$BOOTC_STAGE_ERROR" >&2
        fi
        exit "${BOOTC_STAGE_RC:-0}"
        ;;
    *' --from-downloaded '*)
        if [[ ${TERM_AT:-} == unlock ]]; then
            kill -TERM "$STAGER_PID"
        fi
        exit "${BOOTC_UNLOCK_RC:-0}"
        ;;
    esac
    ;;
*) exit 1 ;;
esac
EOF
    cat >"$dir/bin/podman" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$FIXTURE_STATE/podman-calls"
if [[ $1 == --remote=false ]]; then
    shift
    printf '%s\n' "$*" >>"$FIXTURE_STATE/legacy-calls"
    [[ ! -v CONTAINERS_STORAGE_CONF ]] || exit 99
    case "$*" in
        'info --format {{.Store.GraphRoot}}') echo "$SNOSI_TRANSFER_TEST_ROOT/legacy" ;;
        'image exists ghcr.io/frostyard/snow:latest') : ;;
        'image rm --no-prune ghcr.io/frostyard/snow:latest') exit "${LEGACY_RM_RC:-0}" ;;
        'image untag ghcr.io/frostyard/snow:latest ghcr.io/frostyard/snow:latest') : ;;
        *) exit 99 ;;
    esac
    exit
fi
[[ ${CONTAINERS_STORAGE_CONF:-} == "$SNOSI_TRANSFER_TEST_ROOT/config/bootc-transfer-storage.conf" &&
   ${CONTAINERS_CONF_OVERRIDE:-} == "$SNOSI_TRANSFER_TEST_ROOT/config/bootc-transfer.conf" &&
   ${CONTAINERS_CONF:-} == "${EXPECTED_CONTAINERS_CONF:-}" &&
   ! -v CONTAINER_HOST && ! -v STORAGE_DRIVER ]] || exit 99
case "$1" in
image)
    case "$2" in
    prune) exit 0 ;;
    inspect)
        # Args: image inspect --format FORMAT REF
        format=$4
        ref=${*: -1}
        case "$format" in
        *'{{.Digest}}'*) printf '%s\n' "$PULLED_MANIFEST" ;;
        *'{{.Id}}'*)
            # Queue after package capture, while checking the local tag.
            if [[ ${QUEUE_ROLLBACK_ON:-} == tag-inspect && $ref == ghcr.io/frostyard/snow:latest ]]; then
                touch "$FIXTURE_STATE/rollback-queued"
            fi
            # Inspect by image ID: the verified image itself.
            if [[ $ref == "$PULLED_CONFIG_ID" ]]; then
                printf '%s\n' "$PULLED_CONFIG_ID"
            elif [[ -f $FIXTURE_STATE/tag-id ]]; then
                # Inspect by tag name, with a tag the test moved.
                cat "$FIXTURE_STATE/tag-id"
            else
                printf '%s\n' "$PULLED_CONFIG_ID"
            fi
            ;;
        *'org.opencontainers.image.version'*) printf '%s\n' "${PULLED_VERSION:-20260814141627}" ;;
        *) exit 1 ;;
        esac
        ;;
    *) exit 1 ;;
    esac
    ;;
pull)
    if [[ -v EXPECT_CACHE_SENTINEL ]]; then
        flock -n "$SNOSI_RUN_DIR/update-stage.lock" true && exit 99
        [[ -f $SNOSI_TRANSFER_TEST_ROOT/state/download-in-progress &&
           -f $FIXTURE_STATE/marker-synced ]] || exit 99
        if [[ $EXPECT_CACHE_SENTINEL == yes ]]; then
            [[ -f $SNOSI_TRANSFER_TEST_ROOT/state/storage/sentinel ]] || exit 99
        else
            [[ ! -e $SNOSI_TRANSFER_TEST_ROOT/state/storage/sentinel &&
               ! -e $SNOSI_TRANSFER_TEST_ROOT/runtime/storage/sentinel ]] || exit 99
        fi
        mkdir -p "$SNOSI_TRANSFER_TEST_ROOT/state/storage"
        touch "$SNOSI_TRANSFER_TEST_ROOT/state/storage/downloaded"
    fi
    if [[ ${TERM_AT:-} == pull ]]; then
        kill -TERM "$STAGER_PID"
    fi
    if [[ ${TERM_AT:-} == clean-stop ]]; then
        kill -TERM "$STAGER_PID"
        sleep 0.1
        touch "$FIXTURE_STATE/pull-ended"
        kill -TERM "$$"
        exit 143
    elif [[ ${TERM_AT:-} == crash ]]; then
        kill -KILL "$STAGER_PID"
        exit 137
    fi
    if [[ ${QUEUE_ROLLBACK_ON:-} == pull || ${QUEUE_ROLLBACK_ON:-} == pull-failed ]]; then
        touch "$FIXTURE_STATE/rollback-queued"
    fi
    if [[ ${QUEUE_ROLLBACK_ON:-} == pull-failed ]]; then
        echo 'network is unreachable' >&2
        exit 1
    fi
    if [[ ${PULL_RC:-0} != 0 ]]; then
        printf '%s\n' "${PULL_ERROR:-}" >&2
        exit "$PULL_RC"
    fi
    printf '%s\n' "$PULLED_CONFIG_ID"
    ;;
# ADR-0014 packages.txt capture: bootc-update-stage runs `podman create`,
# `podman cp <cid>:/usr/share/frostyard/. <dir>`, `podman rm -f` before it
# stages. Serve a single fake packages.txt so the capture succeeds.
create) printf 'fakecid\n' ;;
rm) : ;;
cp)
    if [[ ${QUEUE_ROLLBACK_ON:-} == cp ]]; then
        touch "$FIXTURE_STATE/rollback-queued"
    fi
    dest=$3
    mkdir -p "$dest"
    cp "$PACKAGE_FIXTURES/staged.packages.txt" "$dest/snow.packages.txt"
    if [[ ${WITH_NOTES:-} == 1 ]]; then
        cp "$PACKAGE_FIXTURES/staged.whats-new.json" "$dest/snow.whats-new.json"
    fi
    ;;
*) exit 1 ;;
esac
EOF
    chmod +x "$dir/bin/bootc" "$dir/bin/podman"
}

# staged_status BOOTED STAGED TRANSPORT LOCKED -- one `bootc status --format
# json` document. STAGED empty means "no staged deployment"; LOCKED is true or
# false and appears as .status.staged.downloadOnly only when a deployment is
# staged.
staged_status() { # booted staged transport locked
    jq -nc --arg booted "$1" --arg staged "$2" --arg transport "$3" \
        --argjson locked "$4" '
        {spec: {image: {image: "ghcr.io/frostyard/snow:latest", transport: $transport}},
         status: {
            booted: {image: {imageDigest: $booted}},
            staged: (if $staged == ""
                     then {}
                     else {image: {imageDigest: $staged, version: "20260814141626"}, downloadOnly: $locked}
                     end),
            rollback: {image: {}}
         }}'
}

# run_stager WORK BEFORE LOCKED UNLOCKED [env...] -- run the stager in the
# fixture and set CASE_RC to its exit status.
run_stager() { # work before locked unlocked [env...]
    local work=$1 before=$2 locked=$3 unlocked=$4
    shift 4
    set +e
    bootc_transfer_fixture "$work/run"
    PATH="$work/bin:$PATH" env "$@" \
        BOOTC_STATUS_BEFORE="$before" BOOTC_STATUS_LOCKED="$locked" \
        BOOTC_STATUS_UNLOCKED="$unlocked" FIXTURE_STATE="$work/state" \
        PULLED_MANIFEST="$manifest" PULLED_CONFIG_ID="$config_id" \
        PACKAGE_FIXTURES="$PROJECT_ROOT/test/fixtures/pkg-diff" \
        SNOSI_STAGED_PACKAGES_LIB="$PROJECT_ROOT/mkosi.images/base/mkosi.extra/usr/lib/snosi/staged-packages.sh" \
        SNOSI_RUN_DIR="$work/run" SNOSI_TRANSFER_TEST_ROOT="$work/run/transfer-fixture" \
        bash -c 'export STAGER_PID=$$; exec "$@"' bash "$UPDATER" >"$work/output" 2>&1
    CASE_RC=$?
    set -e
}

# assert_strict_pull FILE -- every recorded pull used the strict /usr policy
# and nothing else, and the packages capture never pulled.
assert_strict_pull() { # calls-file description
    local calls=$1 description=$2 pull_line
    pull_line=$(grep -E '^pull ' "$calls" | tail -n1 || true)
    if [[ $pull_line == "pull --quiet --signature-policy $BOOTC_POLICY_PATH ghcr.io/frostyard/snow:latest" ]]; then
        pass "$description pulls under the strict update policy"
    else
        fail "$description pulls under the strict update policy (pull call: '${pull_line:-none}')"
    fi
    if grep -Eq -- '(^| )--policy( |=)' "$calls"; then
        fail "$description adds no other policy flag to its pull"
    else
        pass "$description adds no other policy flag to its pull"
    fi
    if grep -Eq -- '^create .*--pull=never( |$)' "$calls"; then
        pass "$description captures packages without pulling again"
    else
        fail "$description captures packages without pulling again"
    fi
}

# assert_two_phase_stage CALLS DESCRIPTION -- one locked stage, then one
# unlock with `bootc upgrade --quiet --from-downloaded`, in that order. The
# reverse order, or a stage that is not locked, reopens the retag race.
assert_two_phase_stage() { # bootc-calls-file description
    local calls=$1 description=$2 stage_calls line first="" last=""
    local lock_count=0 unlock_count=0
    stage_calls=$(grep -E '^(upgrade|switch) ' "$calls" || true)
    while IFS= read -r line; do
        [[ -z $line ]] && continue
        [[ $line == *'--download-only'* ]] && lock_count=$((lock_count + 1))
        [[ $line == *'--from-downloaded'* ]] && unlock_count=$((unlock_count + 1))
        [[ -z $first ]] && first=$line
        last=$line
    done <<<"$stage_calls"
    if (( lock_count == 1 && unlock_count == 1 )) &&
            [[ $first == *'--download-only'* ]] &&
            [[ $last == 'upgrade --quiet --from-downloaded' ]]; then
        pass "$description stages locked, then unlocks without a new fetch"
    else
        fail "$description stages locked, then unlocks without a new fetch (calls: ${stage_calls//$'\n'/ | })"
    fi
}

has_result() { # output expected-results...
    local output=$1 expected
    shift
    printf -v expected ' [snosi-result=%s]' "$@"
    [[ $(tail -n1 "$output") == *"$expected" ]] &&
        [[ $(grep -oE ' \[snosi-result=[^]]*\]' "$output" | tr -d '\n') == "$expected" ]]
}

run_updater_digest_fixture() { # description booted staged-before staged-after expected-outcome expected-operation results...
    local description=$1 booted=$2 staged_before=$3 staged_after=$4
    local expected_outcome=$5 expected_operation=$6 work before locked unlocked rc operation version=
    shift 6
    local staged_by_bootc=${staged_after:-$staged_before}
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$booted" "$staged_before" containers-storage false)
    locked=$(staged_status "$booted" "$staged_by_bootc" containers-storage true)
    unlocked=$(staged_status "$booted" "$staged_by_bootc" containers-storage false)

    run_stager "$work" "$before" "$locked" "$unlocked"
    rc=$CASE_RC

    operation=$(cat "$work/state/operation" 2>/dev/null || true)
    [[ -z $staged_by_bootc ]] || version=20260814141626
    if [[ $rc -eq 0 ]] && grep -Fqx "outcome=$expected_outcome" "$work/run/update-check" &&
            grep -Fqx "staged_version=$version" "$work/run/update-check" &&
            grep -Fqx 'staged_locked=false' "$work/run/update-check" &&
            grep -Fqx 'rollback_queued=false' "$work/run/update-check" &&
            has_result "$work/output" "$@" &&
            ! grep -q '^error_class=' "$work/run/update-check" && \
            [[ "$operation" == "$expected_operation" ]]; then
        if [[ $expected_outcome == staged ]]; then
            if grep -Fqx "digest=$manifest" "$work/run/update-staged"; then
                pass "$description"
            else
                fail "$description (staged semaphore does not carry the manifest digest)"
            fi
        elif [[ ! -e $work/run/update-staged ]]; then
            pass "$description"
        else
            fail "$description (unexpected staged semaphore)"
        fi
    else
        fail "$description (rc=$rc outcome=$(sed -n 's/^outcome=//p' "$work/run/update-check" 2>/dev/null) operation=${operation:-none}; output: $(<"$work/output"))"
    fi

    # Only the run that really stages proves the pull flag and the two-phase
    # order: a failing stub never reaches them.
    if [[ $rc -eq 0 && "$operation" == upgrade ]]; then
        assert_strict_pull "$work/state/podman-calls" "stager"
        assert_two_phase_stage "$work/state/bootc-calls" "stager"
    fi
}

manifest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
old=sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
replacement=sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
announced=sha256:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
config_id=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
run_updater_digest_fixture "updater recognizes the pulled manifest as current" \
    "$manifest" '' '' current '' nothing-new
run_updater_digest_fixture "updater recognizes the pulled manifest as already staged" \
    "$old" "$manifest" "$manifest" staged '' nothing-new
run_updater_digest_fixture "updater reports having downloaded and unlocked a new deployment separately" \
    "$old" '' "$manifest" staged upgrade new unlocked

"$PROJECT_ROOT/test/snosi-deployments-test.sh" || fail "deployment record contract"

run_deployments_fixture() { # record|fail
    local mode=$1 work before locked unlocked
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' containers-storage false)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)
    if [[ $mode == fail ]]; then
        # Even root cannot replace a directory with mv -T of a regular file.
        mkdir "$work/run/deployments"
    else
        # Observe each replacement and prove the caller is holding the lock.
        cat >"$work/bin/mv" <<'EOF'
#!/bin/bash
if [[ ${*: -1} == "$SNOSI_RUN_DIR/deployments" ]]; then
    if flock -n "$SNOSI_RUN_DIR/update-stage.lock" true; then
        touch "$FIXTURE_STATE/published-without-lock"
    fi
    grep '^staged_locked=' "${*: -2:1}" >>"$FIXTURE_STATE/published"
fi
exec /usr/bin/mv "$@"
EOF
        chmod +x "$work/bin/mv"
    fi
    run_stager "$work" "$before" "$locked" "$unlocked"
    if [[ $CASE_RC != 0 ]] || ! has_result "$work/output" new unlocked ||
            ! grep -Fxq 'outcome=staged' "$work/run/update-check"; then
        fail "deployment record: $mode did not preserve staging and unlock ($(cat "$work/output"))"
    elif [[ $mode == fail ]]; then
        if [[ -d $work/run/deployments ]] && grep -Fq 'could not publish' "$work/output"; then
            pass "a failing deployment writer does not stop staging or unlock"
        else
            fail "forced deployment writer failure was not exercised"
        fi
    elif [[ ! -e $work/state/published-without-lock ]] &&
            [[ $(grep -c '^status ' "$work/state/bootc-calls") == $(wc -l <"$work/state/published") ]] &&
            [[ $(tail -n2 "$work/state/published") == $'staged_locked=true\nstaged_locked=false' ]] &&
            grep -Fxq "staged_digest=$manifest" "$work/run/deployments"; then
        pass "every successful stager status read publishes under the lock, including stage and unlock"
    else
        fail "deployment record did not follow all status reads under the stager lock"
    fi
}
run_deployments_fixture record
run_deployments_fixture fail

run_stager_notes_fixture() { # notes|capture-fails|publish-fails|absent|already-staged|foreign-file|foreign-dir
    local mode=$1 work before locked unlocked saved_umask sidecar foreign="" expected_results=(new unlocked)
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' containers-storage false)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)
    local with_notes=1
    mkdir "$work/tmp"
    case $mode in
        absent|foreign-file) with_notes=0 ;;
        already-staged) before=$unlocked; expected_results=(nothing-new) ;;
        capture-fails)
            cat >"$work/bin/mv" <<'EOF'
#!/bin/bash
if [[ "${*: -2:1}" == */snow.whats-new.json ]]; then
    printf 'partial' >"${*: -1}"
    exit 1
fi
exec /usr/bin/mv "$@"
EOF
            chmod +x "$work/bin/mv"
            ;;
        publish-fails)
            cat >"$work/bin/install" <<'EOF'
#!/bin/bash
if [[ ${*: -1} == */.whats-new.json ]]; then
    printf 'partial' >"${*: -1}"
    exit 1
fi
exec /usr/bin/install "$@"
EOF
            chmod +x "$work/bin/install"
            ;;
    esac
    saved_umask=$(umask)
    umask 077
    if [[ $mode == foreign-* ]]; then
        # Model preexisting entries in sticky /tmp without touching the host
        # namespace. Pin the old bare mktemp calls to known fixture paths;
        # leave directory allocations and explicit templates to real mktemp.
        chmod 1777 "$work/tmp"
        umask 022
        foreign="$work/tmp/legacy-packages.whats-new.json"
        if [[ $mode == foreign-file ]]; then
            printf 'foreign notes\n' >"$foreign"
        else
            mkdir "$foreign"
        fi
        # Rootless CI models the names; privileged runs also set a distinct UID.
        if (( EUID == 0 )); then chown 65534 "$foreign"; fi
        cat >"$work/bin/mktemp" <<'EOF'
#!/bin/bash
if (( $# )); then exec /usr/bin/mktemp "$@"; fi
path="$TMPDIR/error-log"
if [[ -e $path ]]; then path="$TMPDIR/legacy-packages"; fi
(umask 077; set -o noclobber; : >"$path") || exit 1
printf '%s\n' "$path"
EOF
        chmod +x "$work/bin/mktemp"
    fi
    run_stager "$work" "$before" "$locked" "$unlocked" WITH_NOTES="$with_notes" TMPDIR="$work/tmp"
    umask "$saved_umask"
    sidecar="$work/run/staged-packages"
    if [[ $CASE_RC != 0 ]] || ! has_result "$work/output" "${expected_results[@]}" ||
        ! grep -Fxq "digest=$manifest" "$sidecar/identity" ||
        ! cmp -s "$PROJECT_ROOT/test/fixtures/pkg-diff/staged.packages.txt" "$sidecar/packages.txt" ||
        [[ $(stat -Lc '%a' "$work/run" "$sidecar" "$sidecar/identity" "$sidecar/packages.txt" 2>/dev/null) != $'755\n755\n644\n644' ]]; then
        fail "$mode: update and readable package sidecar (output: $(<"$work/output"))"
        return
    fi
    if [[ $mode == notes || $mode == already-staged || $mode == foreign-dir ]]; then
        if ! cmp -s "$PROJECT_ROOT/test/fixtures/pkg-diff/staged.whats-new.json" "$sidecar/whats-new.json" ||
            [[ $(stat -c '%a' "$sidecar/whats-new.json" 2>/dev/null) != 644 ]]; then
            fail "$mode: sidecar must include readable, exact notes bytes"
            return
        fi
    elif [[ -e $sidecar/whats-new.json || -e $sidecar/.whats-new.json ]]; then
        fail "$mode: sidecar must not contain missing or partial notes"
        return
    fi
    if { [[ $mode == foreign-file ]] && ! grep -Fxq 'foreign notes' "$foreign"; } ||
        { [[ $mode == foreign-dir ]] && [[ ! -d $foreign ]]; } ||
        [[ $(find "$work/tmp" -mindepth 1 -maxdepth 1 -printf '%f\n') != "${foreign##*/}" ]]; then
        fail "$mode: stager must leave foreign entries intact and clean up its own scratch files"
        return
    fi
    pass "$mode: staging succeeds and publishes only complete, readable files"
}
for notes_mode in notes already-staged absent capture-fails publish-fails foreign-file foreign-dir; do
    run_stager_notes_fixture "$notes_mode"
done

run_stager_no_image_fixture() {
    local work
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    run_stager "$work" '{}' '' ''
    if [[ $CASE_RC -eq 0 && ! -e $work/state/podman-calls && ! -e $work/run/update-check ]] &&
            has_result "$work/output" nothing-new; then
        pass 'stager reports nothing-new without a bootc image spec'
    else
        fail "stager reports nothing-new without a bootc image spec (rc=$CASE_RC; output: $(<"$work/output"))"
    fi
}
run_stager_no_image_fixture

run_stager_bad_remote_version_fixture() {
    local work before check
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$manifest" '' containers-storage false)
    run_stager "$work" "$before" '' '' PULLED_VERSION=$'old\nerror_class=injected'
    check="$work/run/update-check"
    if [[ $CASE_RC -eq 0 ]] && grep -Fqx 'outcome=current' "$check" &&
            grep -Fqx 'remote_version=' "$check" && ! grep -q '^error_class=' "$check"; then
        pass 'stager rejects multiline remote version metadata without adding another key'
    else
        fail "stager rejects multiline remote version metadata (rc=$CASE_RC; check: $(tr '\n' '|' <"$check"))"
    fi
}
run_stager_bad_remote_version_fixture

run_stager_held_fixture() {
    local work before
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' registry false |
        jq --arg digest "$manifest" '.status.rollback.image = {imageDigest: $digest, version: "20260814141627"}')
    run_stager "$work" "$before" '' ''
    if [[ $CASE_RC -eq 0 ]] && has_result "$work/output" held &&
            grep -Fqx 'outcome=held-rollback' "$work/run/update-check" &&
            grep -Fqx 'rollback_version=20260814141627' "$work/run/update-check" &&
            ! grep -Eq '^(upgrade|switch)( |$)' "$work/state/bootc-calls"; then
        pass 'stager reports held without re-staging the rollback deployment'
    else
        fail "stager reports held without re-staging the rollback deployment: $(<"$work/output")"
    fi
}
run_stager_held_fixture

run_stager_atomic_check_fixture() {
    local work before old_fd old_check=$'outcome=staged\nchecked_at=2026-08-14T14:30:00+00:00\nremote_version=20260814141627'
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$manifest" '' registry false)
    printf '%s\n' "$old_check" >"$work/run/update-check"
    exec {old_fd}<"$work/run/update-check"
    run_stager "$work" "$before" '' ''
    if [[ $CASE_RC -eq 0 && $(cat <&"$old_fd") == "$old_check" &&
            $(stat -c %a "$work/run/update-check") == 644 ]] &&
            grep -Fqx 'outcome=current' "$work/run/update-check"; then
        pass 'publishing update-check replaces the file without changing an open snapshot'
    else
        fail 'publishing update-check replaces the file without changing an open snapshot'
    fi
    exec {old_fd}<&-
}
run_stager_atomic_check_fixture

# The version comes from the rollback deployment, not the booted image or
# the remote image. Absent and unusable versions still produce an empty key.
run_rollback_version_fixture() { # rollback-json expected-version description
    local work status check
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    status=$(staged_status "$manifest" '' containers-storage false |
        jq --argjson rollback "$1" '
            .status.rollback = $rollback | .status.booted.image.version = "20260813120000"')
    run_stager "$work" "$status" '' ''
    check="$work/run/update-check"
    if [[ $CASE_RC -eq 0 ]] && grep -Fqx 'outcome=current' "$check" &&
            [[ $(grep -c '^rollback_version=' "$check" || true) == 1 ]] &&
            grep -Fqx "rollback_version=$2" "$check" && ! grep -q '^error_class=' "$check"; then
        pass "$3"
    else
        fail "$3 (rc=$CASE_RC; check: $(tr '\n' '|' <"$check"))"
    fi
}
run_rollback_version_fixture '{"image":{"version":"20260812120000"}}' '20260812120000' \
    'check records the version of the rollback deployment'
run_rollback_version_fixture null '' 'check records an empty rollback_version without a rollback deployment'
run_rollback_version_fixture '{"image":{"imageDigest":"sha256:rollback"}}' '' \
    'check records an empty rollback_version without version metadata'
run_rollback_version_fixture '{"image":{"version":"old\nerror_class=other"}}' '' \
    'check rejects multiline rollback metadata without adding another key'

# A queued rollback takes precedence over a newer digest, even when the
# rollback was queued after the first status read, while Podman was pulling.
run_stager_rollback_queued_fixture() { # timing transport staged-before [booted]
    local at=$1 transport=$2 staged_before=$3 booted=${4:-$old} work before queued locked unlocked calls_ok=1
    local version="" flag=false
    if [[ -n $staged_before ]]; then
        version=20260814141626 flag=true
        if [[ $at == before ]]; then flag=false; fi
    fi
    local timing
    case $at in
        before) timing='before the run' ;;
        pull) timing='during the pull' ;;
        pull-failed) timing='during a failed pull' ;;
        cp) timing='during package capture' ;;
        tag-inspect) timing='during the local tag check' ;;
    esac
    local description="stager preserves a rollback queued $timing ($transport${staged_before:+, staged_locked=$flag})"
    [[ $booted != "$manifest" ]] || description+=" (published digest already booted)"
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$booted" "$staged_before" "$transport" true |
        jq --arg rollback "$replacement" '.status.rollback.image.imageDigest = $rollback')
    queued=$(jq '.status.rollbackQueued = true | .status.rollback.image.version = "20260812120000"' <<<"$before")
    if [[ $at == before ]]; then
        # Keep both facts when a manual update is ready despite a queued rollback.
        queued=$(jq '.status.staged.downloadOnly = false' <<<"$queued")
        before=$queued
    fi
    locked=$(staged_status "$old" "$manifest" "$transport" true)
    unlocked=$(staged_status "$old" "$manifest" "$transport" false)
    printf 'digest=%s\n' "$replacement" >"$work/run/update-staged"

    run_stager "$work" "$before" "$locked" "$unlocked" BOOTC_STATUS_QUEUED="$queued" QUEUE_ROLLBACK_ON="$at"
    if [[ $at == before ]]; then
        [[ ! -e $work/state/podman-calls ]] || calls_ok=0
    else
        [[ -f $work/state/rollback-queued ]] || calls_ok=0
    fi
    if [[ $CASE_RC -eq 0 && $calls_ok -eq 1 ]] &&
            grep -Fqx 'outcome=rollback-queued' "$work/run/update-check" &&
            grep -Fqx 'rollback_version=20260812120000' "$work/run/update-check" &&
            grep -Fqx "staged_version=$version" "$work/run/update-check" &&
            grep -Fqx "staged_locked=$flag" "$work/run/update-check" &&
            grep -Fqx 'rollback_queued=true' "$work/run/update-check" &&
            has_result "$work/output" going-back &&
            ! grep -q '^error_class=' "$work/run/update-check" &&
            [[ ! -e $work/run/update-staged ]] &&
            ! grep -Eq '^(upgrade|switch)( |$)' "$work/state/bootc-calls"; then
        pass "$description"
    else
        fail "$description (rc=$CASE_RC; calls: $(tr '\n' '|' <"$work/state/bootc-calls"); output: $(<"$work/output"))"
    fi
}
run_stager_rollback_queued_fixture before registry ''
run_stager_rollback_queued_fixture before registry "$manifest"
run_stager_rollback_queued_fixture pull registry ''
run_stager_rollback_queued_fixture pull containers-storage ''
run_stager_rollback_queued_fixture pull containers-storage "$manifest"
run_stager_rollback_queued_fixture cp registry ''

run_stager_rollback_queued_fixture pull-failed registry ''
run_stager_rollback_queued_fixture pull registry '' "$manifest"
run_stager_rollback_queued_fixture cp containers-storage "$manifest"
run_stager_rollback_queued_fixture tag-inspect registry ''

# Full /run: preserving the queued rollback is still mandatory, but a failed
# update-check write is not a successful check.
run_stager_rollback_write_failure_fixture() {
    local work queued
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    queued=$(staged_status "$old" '' registry false | jq '.status.rollbackQueued = true')
    printf 'outcome=current\n' >"$work/run/update-check"
    # Simulate a failed final rename (such as a full /run). The old complete
    # record should remain readable, and the temp file should be removed.
    cat >"$work/bin/mv" <<'EOF'
#!/bin/bash
if [[ ${*: -1} == "$SNOSI_RUN_DIR/update-check" ]]; then
    echo 'mv: No space left on device' >&2
    exit 1
fi
exec /bin/mv "$@"
EOF
    chmod +x "$work/bin/mv"
    run_stager "$work" "$queued" "$queued" "$queued" LC_ALL=C
    if [[ $CASE_RC -ne 0 && ! -e $work/state/podman-calls ]] &&
            grep -Fq 'No space left on device' "$work/output" &&
            [[ $(<"$work/run/update-check") == 'outcome=current' ]] &&
            [[ -z $(find "$work/run" -name '.update-check.*' -print) ]] &&
            ! grep -Fq '[snosi-result=' "$work/output" &&
            grep -Fqx 'status --format json' "$work/state/bootc-calls" &&
            ! grep -qE '^(upgrade|switch)( |$)|^A rollback is queued; stopping the update check\.' \
                "$work/state/bootc-calls" "$work/output"; then
        pass "stager fails if it cannot record a queued rollback, without touching the deployment"
    else
        fail "stager fails if it cannot record a queued rollback, without touching the deployment (rc=$CASE_RC)"
    fi
}
run_stager_rollback_write_failure_fixture

# Rollback can be queued after the lock-only stage command. If bootc has
# removed the fresh stage, that is an intentional rollback, not a bad digest.
# Even if the staged image is still present, the stager must not unlock it.
run_stager_rollback_after_stage_fixture() { # staged-after-command [stage-exit]
    local remaining=$1 stage_rc=${2:-0} work before locked unlocked
    local -a results=(going-back)
    local description="stager preserves a rollback that removes a just-staged deployment"
    if [[ -n $remaining ]]; then
        description='stager reports a verified new download but does not unlock it after rollback is queued'
        results=(new going-back)
    fi
    [[ $stage_rc -eq 0 ]] || description='stager honors rollback after the stage command fails'
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' registry false)
    locked=$(staged_status "$old" "$remaining" registry true | jq '.status.rollbackQueued = true')
    unlocked=$(staged_status "$old" "$manifest" registry false)
    printf 'digest=%s\n' "$replacement" >"$work/run/update-staged"

    run_stager "$work" "$before" "$locked" "$unlocked" BOOTC_STAGE_RC="$stage_rc"
    if [[ $CASE_RC -eq 0 && ! -e $work/run/update-staged ]] &&
            grep -Fqx 'outcome=rollback-queued' "$work/run/update-check" &&
            has_result "$work/output" "${results[@]}" &&
            ! grep -q '^error_class=' "$work/run/update-check" &&
            grep -Eq '^switch .*--download-only' "$work/state/bootc-calls" &&
            ! grep -Fq -- '--from-downloaded' "$work/state/bootc-calls"; then
        pass "$description"
    else
        fail "$description (rc=$CASE_RC; calls: $(tr '\n' '|' <"$work/state/bootc-calls"); output: $(<"$work/output"))"
    fi
}
run_stager_rollback_after_stage_fixture ''
run_stager_rollback_after_stage_fixture "$manifest"
run_stager_rollback_after_stage_fixture '' 1

# Exercise both unlock callers: a fresh stage and a previously locked one.
# A rollback that removes the stage during unlock is not a digest mismatch.
run_stager_rollback_during_unlock_fixture() { # staged-before unlock-exit [staged-after]
    local previous=$1 unlock_rc=$2 remaining=${3:-} work before locked unlocked
    local -a results=()
    local description="stager honors rollback during unlock of a fresh stage (unlock exit=$unlock_rc)"
    if [[ -n $previous ]]; then
        description="stager honors rollback during unlock of a previously locked deployment (unlock exit=$unlock_rc)"
    else
        results+=(new)
    fi
    if [[ -n $remaining ]]; then
        description+=' (stage retained)'
        [[ $unlock_rc -ne 0 ]] || results+=(unlocked)
    fi
    results+=(going-back)
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" "$previous" containers-storage true)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$remaining" containers-storage false | jq '.status.rollbackQueued = true')
    printf 'digest=%s\n' "$replacement" >"$work/run/update-staged"

    run_stager "$work" "$before" "$locked" "$unlocked" BOOTC_UNLOCK_RC="$unlock_rc"
    if [[ $CASE_RC -eq 0 && ! -e $work/run/update-staged ]] &&
            grep -Fqx 'outcome=rollback-queued' "$work/run/update-check" &&
            has_result "$work/output" "${results[@]}" &&
            ! grep -q '^error_class=' "$work/run/update-check" &&
            grep -Fqx 'upgrade --quiet --from-downloaded' "$work/state/bootc-calls" &&
            ! grep -Eq 'staged deployment (changed during unlock|is still download-only)' "$work/output"; then
        pass "$description"
    else
        fail "$description (rc=$CASE_RC; calls: $(tr '\n' '|' <"$work/state/bootc-calls"); output: $(<"$work/output"))"
    fi
}
run_stager_rollback_during_unlock_fixture '' 0
run_stager_rollback_during_unlock_fixture "$manifest" 0
run_stager_rollback_during_unlock_fixture '' 1
run_stager_rollback_during_unlock_fixture '' 0 "$manifest"
run_stager_rollback_during_unlock_fixture "$manifest" 0 "$manifest"
run_stager_rollback_during_unlock_fixture '' 1 "$manifest"

# A tag that another root process replaces while bootc stages: the locked
# deployment is the replacement, not the verified image. It must stay locked,
# so bootc-finalize-staged never finalizes it and it never boots.
run_stager_retag_race_fixture() { # transport expected-operation description
    local transport=$1 expected_operation=$2 description=$3
    local work before locked unlocked rc operation
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" "$announced" "$transport" false)
    printf 'digest=%s\n' "$announced" >"$work/run/update-staged"
    locked=$(staged_status "$old" "$replacement" "$transport" true)
    unlocked=$(staged_status "$old" "$replacement" "$transport" false)

    run_stager "$work" "$before" "$locked" "$unlocked"
    rc=$CASE_RC

    operation=$(cat "$work/state/operation" 2>/dev/null || true)
    if [[ $rc -ne 0 ]] && grep -Fqx 'outcome=failed' "$work/run/update-check" && \
            [[ "$operation" == "$expected_operation" ]] && \
            [[ ! -e $work/run/update-staged ]] && \
            ! grep -Fq -- '--from-downloaded' "$work/state/bootc-calls" && \
            grep -Fqx 'staged_version=20260814141626' "$work/run/update-check" &&
            grep -Fqx 'staged_locked=true' "$work/run/update-check" &&
            ! grep -Fq '[snosi-result=' "$work/output" &&
            grep -Fq 'left locked, it will not apply' "$work/output"; then
        pass "a tag replaced while bootc stages is never unlocked ($description)"
    else
        fail "a tag replaced while bootc stages is never unlocked ($description) (rc=$rc outcome=$(sed -n 's/^outcome=//p' "$work/run/update-check" 2>/dev/null) operation=${operation:-none}; calls: $(tr '\n' '|' <"$work/state/bootc-calls" 2>/dev/null); output: $(<"$work/output"))"
    fi
}
run_stager_retag_race_fixture containers-storage upgrade "upgrade path"
run_stager_retag_race_fixture registry switch "switch path"

# A bootc that ignores `--download-only` leaves the deployment unlocked, so
# the guard the stage relies on does not exist. Do not report success.
run_stager_ignored_lock_fixture() {
    local work before locked unlocked rc operation
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" "$announced" containers-storage false)
    printf 'digest=%s\n' "$announced" >"$work/run/update-staged"
    locked=$(staged_status "$old" "$manifest" containers-storage false)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)

    run_stager "$work" "$before" "$locked" "$unlocked"
    rc=$CASE_RC

    operation=$(cat "$work/state/operation" 2>/dev/null || true)
    if [[ $rc -ne 0 ]] && grep -Fqx 'outcome=failed' "$work/run/update-check" && \
            [[ "$operation" == upgrade ]] && \
            [[ ! -e $work/run/update-staged ]] && \
            ! grep -Fq -- '--from-downloaded' "$work/state/bootc-calls" && \
            grep -Fq 'did not lock the staged deployment' "$work/output"; then
        pass "stager refuses to report success when bootc ignores --download-only"
    else
        fail "stager refuses to report success when bootc ignores --download-only (rc=$rc outcome=$(sed -n 's/^outcome=//p' "$work/run/update-check" 2>/dev/null) operation=${operation:-none}; output: $(<"$work/output"))"
    fi
}
run_stager_ignored_lock_fixture

# A previous run can stage locked and then fail before the unlock. The next
# run must unlock that deployment, or it never applies.
run_stager_locked_already_staged_fixture() {
    local work before locked unlocked rc operation
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" "$manifest" containers-storage true)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)

    run_stager "$work" "$before" "$locked" "$unlocked"
    rc=$CASE_RC

    operation=$(cat "$work/state/operation" 2>/dev/null || true)
    if [[ $rc -eq 0 ]] && grep -Fqx 'outcome=staged' "$work/run/update-check" && \
            [[ -z "$operation" ]] && has_result "$work/output" unlocked &&
            grep -Fqx 'staged_locked=false' "$work/run/update-check" &&
            grep -Fqx "digest=$manifest" "$work/run/update-staged" && \
            grep -Fqx 'upgrade --quiet --from-downloaded' "$work/state/bootc-calls"; then
        pass "stager unlocks a download-only deployment left staged by an earlier run"
    else
        fail "stager unlocks a download-only deployment left staged by an earlier run (rc=$rc outcome=$(sed -n 's/^outcome=//p' "$work/run/update-check" 2>/dev/null) operation=${operation:-none}; calls: $(tr '\n' '|' <"$work/state/bootc-calls" 2>/dev/null); output: $(<"$work/output"))"
    fi
}
run_stager_locked_already_staged_fixture

# Terminate the real stager from a stub while the parent is waiting. Exercise
# the uninitialized result, a pending download, and a previously locked stage.
run_stager_term_fixture() { # step staged-before
    local step=$1 previous=$2 work before locked calls timing='pull'
    case $step in
        stage) timing='a locked replacement before unlock' ;;
        unlock) timing="unlock of a ${previous:+previously }staged deployment" ;;
    esac
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    if [[ $step == stage ]]; then
        before=$(staged_status "$old" "$announced" containers-storage false)
        printf 'digest=%s\n' "$announced" >"$work/run/update-staged"
    else
        before=$(staged_status "$old" "$previous" containers-storage true)
    fi
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    printf 'outcome=current\n' >"$work/run/update-check"
    run_stager "$work" "$before" "$locked" "$locked" TERM_AT="$step"
    case $step in
        pull) calls=$(grep -c '^pull ' "$work/state/podman-calls" || true) ;;
        stage)
            calls=$(grep -cF -- 'upgrade --quiet --download-only' "$work/state/bootc-calls" || true)
            if grep -qF -- '--from-downloaded' "$work/state/bootc-calls"; then
                fail 'SIGTERM after the locked replacement did not stop before unlock'
            fi
            ;;
        unlock) calls=$(grep -cF -- 'upgrade --quiet --from-downloaded' "$work/state/bootc-calls" || true) ;;
    esac
    if [[ $CASE_RC -eq 143 && $calls == 1 && ! -e $work/run/update-staged &&
            $(<"$work/run/update-check") == 'outcome=current' ]] &&
            ! grep -Fq '[snosi-result=' "$work/output"; then
        pass "SIGTERM during $timing emits no result tag"
    else
        fail "SIGTERM during $timing emits no result tag (rc=$CASE_RC; output: $(<"$work/output"))"
    fi
}
run_stager_term_fixture pull ''
run_stager_term_fixture stage ''
run_stager_term_fixture unlock ''
run_stager_term_fixture unlock "$manifest"

run_stager_failed_unlock_fixture() { # command|status|both|already-staged
    local failure=$1 work before locked recovery check unlocked flag=true version=20260814141626 rollback_version=20260812120000
    local -a env=(BOOTC_UNLOCK_RC=1)
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" "$announced" containers-storage false)
    locked=$(staged_status "$old" "$manifest" containers-storage true |
        jq --arg version "$rollback_version" '.status.rollback.image.version = $version')
    [[ $failure != already-staged ]] || before=$locked
    [[ $failure != status ]] || env=()
    if [[ $failure == status || $failure == both ]]; then
        env+=(FAIL_STATUS_AFTER_UNLOCK=yes)
        flag='' version='' rollback_version=''
    fi
    recovery=$(jq --arg digest "$replacement" '.status.rollback.image.imageDigest = $digest' <<<"$locked")
    printf 'digest=%s\n' "$announced" >"$work/run/update-staged"
    run_stager "$work" "$before" "$locked" "$recovery" "${env[@]}"
    check="$work/run/update-check"
    if [[ $CASE_RC -ne 0 && ! -e $work/run/update-staged ]] &&
            grep -Fqx 'upgrade --quiet --from-downloaded' "$work/state/bootc-calls" &&
            grep -Fqx 'outcome=failed' "$check" &&
            grep -Fqx "staged_locked=$flag" "$check" &&
            grep -Fqx "staged_version=$version" "$check" &&
            grep -Fqx "rollback_version=$rollback_version" "$check" &&
            grep -Fqx "rollback_queued=${flag:+false}" "$check" &&
            ! grep -Fq '[snosi-result=' "$work/output"; then
        pass "failed unlock ($failure) records no success tags or stale observations"
    else
        fail "failed unlock ($failure) records no success tags or stale observations (rc=$CASE_RC; check: $(tr '\n' '|' <"$check"); output: $(<"$work/output"))"
    fi
    if grep -Fxq "previous_digest=${flag:+$replacement}" "$work/run/deployments"; then
        pass "failed unlock ($failure) publishes the recovery read only if it succeeded"
    else
        fail "failed unlock ($failure) did not preserve the last successful deployment observation"
    fi
    if [[ $failure == command ]]; then
        rm -- "$work/state/bootc-calls" "$work/state/operation"
        unlocked=$(staged_status "$old" "$manifest" containers-storage false)
        run_stager "$work" "$locked" "$locked" "$unlocked"
        if [[ $CASE_RC -eq 0 && ! -e $work/state/operation ]] &&
                has_result "$work/output" unlocked &&
                grep -Fqx "digest=$manifest" "$work/run/update-staged"; then
            pass 'the next run unlocks and announces the replacement without staging it again'
        else
            fail "the next run did not announce the replacement (rc=$CASE_RC; output: $(<"$work/output"))"
        fi
    fi
}
run_stager_failed_unlock_fixture command
run_stager_failed_unlock_fixture status
run_stager_failed_unlock_fixture both
run_stager_failed_unlock_fixture already-staged

run_stager_failed_stage_fixture() {
    local work before
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" "$announced" containers-storage false)
    printf 'digest=%s\n' "$announced" >"$work/run/update-staged"
    run_stager "$work" "$before" "$before" "$before" BOOTC_STAGE_RC=1
    if [[ $CASE_RC -eq 1 && -e $work/state/operation ]] &&
            ! grep -Fq -- '--from-downloaded' "$work/state/bootc-calls" &&
            grep -Fqx 'outcome=failed' "$work/run/update-check" &&
            grep -Fqx "digest=$announced" "$work/run/update-staged"; then
        pass 'a failed stage that leaves the earlier deployment unlocked keeps its announcement'
    else
        fail "failed stage did not keep the unchanged deployment announced (rc=$CASE_RC; output: $(<"$work/output"))"
    fi
}
run_stager_failed_stage_fixture

run_stager_insufficient_space_fixture() {
    local work before
    local error='Insufficient free space for ghcr.io/frostyard/snow:latest (available: 2.4 GB required: 3.1 GB)'
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' containers-storage false)
    run_stager "$work" "$before" "$before" "$before" BOOTC_STAGE_RC=1 BOOTC_STAGE_ERROR="$error"
    if [[ $CASE_RC -eq 1 ]] &&
            [[ ! -e $work/run/transfer-fixture/state/download-in-progress ]] &&
            grep -Fqx 'outcome=failed' "$work/run/update-check" &&
            grep -Fqx 'error_class=disk_space' "$work/run/update-check" &&
            grep -Fqx "$error" "$work/output" &&
            ! grep -Fq "$error" "$work/run/update-check"; then
        pass 'a bootc insufficient-space refusal keeps the cache and records disk_space without the error text'
    else
        fail "bootc insufficient-space refusal did not preserve the cache or report disk_space (rc=$CASE_RC; check: $(<"$work/run/update-check"))"
    fi
}
run_stager_insufficient_space_fixture

notify_space_fixture() {
    local work=$1 expected=$2 label=$3
    if PATH="$work/bin:$PATH" XDG_RUNTIME_DIR="$work/runtime" XDG_STATE_HOME="$work/user-state" \
            NOTICE_LOG="$work/sent" bash "$work/notifier" && [[ $(wc -l <"$work/sent") == "$expected" ]]; then
        pass "$label"
    else
        fail "$label"
    fi
}

run_space_notice_fixture() {
    local work before locked unlocked notice first second error
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' containers-storage false)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)
    notice="$work/run/update-space-failure"
    mkdir "$work/runtime"
    touch "$work/sent"
    sed "s|NOTICE=/run/snosi/update-space-failure|NOTICE=$notice|" \
        "$PROJECT_ROOT/shared/snow/tree/usr/libexec/bootc-update-space-notify" >"$work/notifier"
    cat >"$work/bin/notify-send" <<'EOF'
#!/bin/bash
printf 'sent\n' >>"$NOTICE_LOG"
EOF
    chmod +x "$work/bin/notify-send"
    error='writing blob: No space left on device'
    run_stager "$work" "$before" "$before" "$before" PULL_RC=1 PULL_ERROR="$error"
    if [[ $CASE_RC != 1 || -e $notice ]]; then
        fail 'a direct stager invocation does not publish a desktop space notice'
    fi
    run_stager "$work" "$before" "$before" "$before" SNOSI_UPDATE_BACKGROUND=1 \
        PULL_RC=1 PULL_ERROR='network is unreachable'
    if [[ $CASE_RC != 1 || -e $notice ]]; then
        fail 'a background network failure does not publish a desktop space notice'
    fi
    run_stager "$work" "$before" "$before" "$before" SNOSI_UPDATE_BACKGROUND=1 \
        PULL_RC=1 PULL_ERROR="$error" REMOTE_MANIFEST=first
    if [[ $CASE_RC != 1 || ! -s $notice || $(stat -c %a "$notice") != 644 ]] ||
            ! grep -Fqx 'error_class=disk_space' "$work/run/update-check"; then
        fail 'a background pull ENOSPC publishes a readable space failure record'
        return
    fi
    first=$(<"$notice")
    notify_space_fixture "$work" 1 'the first failure for a digest notifies'
    run_stager "$work" "$before" "$before" "$before" SNOSI_UPDATE_BACKGROUND=1 \
        PULL_RC=1 PULL_ERROR='network is unreachable'
    if [[ $(<"$notice") != "$first" ]]; then
        fail 'a network failure leaves the pending space notice alone'
    fi
    run_stager "$work" "$before" "$before" "$before" SNOSI_UPDATE_BACKGROUND=1 \
        PULL_RC=1 PULL_ERROR="$error"
    if [[ $(<"$notice") != "$first" ]]; then
        fail 'an unknown digest keeps the last known digest within the same check history'
    fi
    # Restart: both system and user /run vanish, but the home and /var survive.
    rm -rf -- "${work:?}/run" "${work:?}/runtime"
    mkdir "$work/run" "$work/runtime"
    run_stager "$work" "$before" "$before" "$before" SNOSI_UPDATE_BACKGROUND=1 REMOTE_MANIFEST=first \
        BOOTC_STAGE_RC=1 BOOTC_STAGE_ERROR='Insufficient free space for ghcr.io/frostyard/snow:latest'
    if [[ $CASE_RC != 1 || $(<"$notice") != "$first" ]]; then
        fail 'the same digest has the same space failure record after restart'
    fi
    notify_space_fixture "$work" 1 'the same failing digest is silent after restart'
    run_stager "$work" "$before" "$before" "$before" SNOSI_UPDATE_BACKGROUND=1 \
        PULL_RC=1 PULL_ERROR="$error" REMOTE_MANIFEST=second
    second=$(<"$notice")
    if [[ -z $second || $second == "$first" ]]; then
        fail 'a different update gets its own space failure record'
    fi
    notify_space_fixture "$work" 2 'a different failing digest notifies'
    rm -f -- "$work/state/bootc-calls"
    run_stager "$work" "$before" "$locked" "$unlocked" SNOSI_UPDATE_BACKGROUND=1
    if [[ $CASE_RC != 0 || -e $notice || ! -e $work/run/update-staged ]]; then
        fail 'a successful check clears the space notice and still announces the ready update'
    fi
    # Restart again, without running the notifier between success and restart.
    rm -rf -- "${work:?}/run" "${work:?}/runtime"
    mkdir "$work/run" "$work/runtime"
    rm -f -- "$work/state/bootc-calls"
    run_stager "$work" "$before" "$before" "$before" SNOSI_UPDATE_BACKGROUND=1 \
        PULL_RC=1 PULL_ERROR="$error" REMOTE_MANIFEST=second
    local next
    next=$(<"$notice")
    if [[ $next == "$second" || ${next%% *} != "${second%% *}" ]]; then
        fail 'a successful check resets the acknowledgement without changing the digest'
    fi
    notify_space_fixture "$work" 3 'success while logged out rearms the same digest across restart'
}
run_space_notice_fixture

# The stager runs as root and root can carry dotfiles and environment that
# point at a permissive policy. None of them may change its own pull: the
# strict policy path is a literal in immutable /usr (ADR-0025).
run_stager_hostile_env_fixture() {
    local work before locked unlocked rc pull_line permissive
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' containers-storage false)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)
    permissive="$work/permissive-policy.json"
    printf '{"default": [{"type": "insecureAcceptAnything"}]}\n' >"$permissive"
    mkdir -p "$work/home/.config/containers"
    cp "$permissive" "$work/home/.config/containers/policy.json"

    run_stager "$work" "$before" "$locked" "$unlocked" \
        HOME="$work/home" CONTAINERS_POLICY="$permissive" \
        SIGNATURE_POLICY="$permissive" BOOTC_POLICY="$permissive" \
        CONTAINERS_CONF="$permissive" EXPECTED_CONTAINERS_CONF="$permissive" CONTAINERS_STORAGE_CONF="$permissive" \
        CONTAINER_HOST=unix:///tmp/unwanted.sock STORAGE_DRIVER=vfs
    rc=$CASE_RC

    if [[ $rc -eq 0 ]] && grep -Fqx 'outcome=staged' "$work/run/update-check"; then
        pass "stager cannot bypass its strict policy under a hostile environment"
    else
        fail "stager cannot bypass its strict policy under a hostile environment (rc=$rc outcome=$(sed -n 's/^outcome=//p' "$work/run/update-check" 2>/dev/null); output: $(<"$work/output"))"
    fi
    pull_line=$(grep -E '^pull ' "$work/state/podman-calls" | tail -n1 || true)
    if [[ $pull_line == "pull --quiet --signature-policy $BOOTC_POLICY_PATH ghcr.io/frostyard/snow:latest" ]]; then
        pass "stager keeps the strict update policy path under a hostile environment"
    else
        fail "stager keeps the strict update policy path under a hostile environment (pull call: '${pull_line:-none}')"
    fi
}
run_stager_hostile_env_fixture

run_transfer_fixture() {
    local kind=$1 work before locked unlocked fixture graph marker
    local expected=yes pull_rc=0 import_rc=0 import_error="" stop="" remote_manifest="" booted=$old
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    fixture=$work/run/transfer-fixture
    graph=$fixture/state/storage
    marker=$fixture/state/download-in-progress
    mkdir -p "$graph" "$fixture/runtime/storage" "$fixture/legacy"
    chmod 700 "$fixture/state" "$fixture/runtime"
    touch "$graph/sentinel" "$fixture/runtime/storage/sentinel" "$fixture/legacy/unrelated-image"
    cat >"$work/bin/sync" <<'STUB'
#!/bin/bash
marker=$SNOSI_TRANSFER_TEST_ROOT/state/download-in-progress
if [[ $1 == -f ]]; then
    [[ -f $marker && $3 == "${marker%/*}" ]] || exit 99
    if [[ ${TERM_AT:-} == clean-stop ]]; then
        [[ -f $FIXTURE_STATE/pull-ended ]] || exit 99
        kill -TERM "$STAGER_PID"
    fi
    touch "$FIXTURE_STATE/store-synced"
elif [[ $2 == "$marker" ]]; then
    [[ -f $marker ]] || exit 99
    touch "$FIXTURE_STATE/marker-synced"
else
    [[ ! -e $marker && -e $FIXTURE_STATE/store-synced ]] || exit 99
fi
STUB
    chmod +x "$work/bin/sync"
    case $kind in
        interrupted|mount|reset-fails) touch "$marker"; expected=no ;;
        unsafe) ln -s "$fixture/legacy/unrelated-image" "$marker" ;;
        pull-error) pull_rc=125 ;;
        pull-signal) pull_rc=143 ;;
        import-error) import_rc=1 ;;
        import-signal)
            import_rc=143
            import_error='No space left on device'
            ;;
        clean-stop|crash) stop=$kind ;;
        current|current-dirty)
            remote_manifest='{"schemaVersion":2,"image":"booted fixture"}'
            booted=$(printf '%s' "$remote_manifest" | sha256sum)
            booted=sha256:${booted%% *}
            if [[ $kind == current-dirty ]]; then
                touch "$marker"
            fi
            ;;
    esac
    case $kind in
        reset-fails)
            cat >"$work/bin/rm" <<'STUB'
#!/bin/bash
[[ $1 != -rf || $2 != --one-file-system ]] || exit 1
exec /usr/bin/rm "$@"
STUB
            chmod +x "$work/bin/rm"
            ;;
        mount)
            # Parent appears first, child uses mountinfo's space escape.
            printf '1 0 0:1 / %s - none none rw\n' "$graph/merged" "$graph/merged/child\040dir" "$fixture/legacy" >"$fixture/mountinfo"
            cat >"$work/bin/umount" <<'STUB'
#!/bin/bash
[[ $1 == --no-canonicalize && $2 == -- ]] || exit 99
flock -n "$SNOSI_RUN_DIR/update-stage.lock" true && exit 99
printf '%s\n' "$3" >>"$FIXTURE_STATE/unmounted"
encoded=${3// /\\040}
table=$SNOSI_TRANSFER_TEST_ROOT/mountinfo
TARGET="$encoded" awk '$5 != ENVIRON["TARGET"]' "$table" >"$table.new" && mv "$table.new" "$table"
STUB
            chmod +x "$work/bin/umount"
            ;;
    esac
    before=$(staged_status "$booted" '' containers-storage false)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)
    run_stager "$work" "$before" "$locked" "$unlocked" EXPECT_CACHE_SENTINEL="$expected" \
        LEGACY_RM_RC=2 PULL_RC="$pull_rc" BOOTC_STAGE_RC="$import_rc" BOOTC_STAGE_ERROR="$import_error" \
        TERM_AT="$stop" REMOTE_MANIFEST="$remote_manifest"
    case $kind in
        healthy|interrupted|mount)
            if [[ $CASE_RC == 0 && -f $graph/downloaded && -f $fixture/legacy/unrelated-image &&
                  ! -e $marker && -f $work/state/store-synced ]] &&
               diff -u <(printf '%s\n' 'info --format {{.Store.GraphRoot}}' \
                   'image exists ghcr.io/frostyard/snow:latest' 'image rm --no-prune ghcr.io/frostyard/snow:latest' \
                   'image untag ghcr.io/frostyard/snow:latest ghcr.io/frostyard/snow:latest') "$work/state/legacy-calls"; then
                pass "$kind cache: downloads and stages under the lock; legacy deletion/untag is limited to the exact OS tag"
            else
                fail "$kind cache: did not recover/update safely ($(cat "$work/output"))"
            fi
            if [[ $kind == mount ]]; then
                if diff -u <(printf '%s\n' "$graph/merged/child dir" "$graph/merged") "$work/state/unmounted"; then
                    pass 'unmounts only private leftover mounts, deepest first'
                else
                    fail 'leftover mount cleanup touched the wrong mounts or used the wrong order'
                fi
            fi
            ;;
        reset-fails|unsafe)
            if [[ $CASE_RC != 0 && ! -s $work/state/podman-calls && ! -e $work/state/legacy-calls &&
                  ! -e $work/state/operation && -f $graph/sentinel && -f $marker ]] &&
                  grep -Fq 'stopping before download or staging' "$work/output" &&
                  grep -Fxq 'outcome=failed' "$work/run/update-check"; then
                pass "$kind cache: failure is reported and no download or staging was attempted"
            else
                fail "$kind cache: preflight did not fail safely ($(cat "$work/output"))"
            fi
            ;;
        pull-error)
            if [[ $CASE_RC != 0 && -f $graph/sentinel && ! -e $marker &&
                  -f $work/state/store-synced && ! -e $work/state/operation ]]; then
                pass 'normal pull failure syncs and retains cache, without staging'
            else
                fail "normal pull failure did not preserve the cache ($(cat "$work/output"))"
            fi
            ;;
        clean-stop)
            if [[ $CASE_RC == 143 && -f $graph/sentinel && ! -e $marker &&
                  -f $work/state/store-synced && ! -e $work/state/operation ]]; then
                pass 'managed TERM flushes after foreground pull ends, keeps layers and does not stage'
            else
                fail "managed TERM did not keep the cache safely ($(cat "$work/output"))"
            fi
            ;;
        current|current-dirty)
            if [[ $CASE_RC == 0 && -f $graph/sentinel && ! -e $work/state/marker-synced &&
                  ! -e $work/state/store-synced && ! -e $work/state/operation ]] &&
                    grep -Fxq 'outcome=current' "$work/run/update-check" &&
                    ! grep -q '^pull ' "$work/state/podman-calls" &&
                    { [[ $kind == current && ! -e $marker ]] || [[ $kind == current-dirty && -f $marker ]]; }; then
                pass "$kind: already-current check does not pull, reset, set or clear the marker"
            else
                fail "$kind did not leave the marker and cache alone ($(cat "$work/output"))"
            fi
            ;;
        import-signal)
            if [[ $CASE_RC == 143 && -f $marker && ! -e $work/state/store-synced ]] &&
                  grep -Fqx "$import_error" "$work/output"; then
                pass 'a signaled import leaves the marker even if it logged a space error'
            else
                fail "signaled import did not leave the marker (rc=$CASE_RC; output: $(<"$work/output"))"
            fi
            ;;
        pull-signal|import-error|crash)
            if [[ $CASE_RC != 0 && -f $marker && ! -e $work/state/store-synced ]]; then
                pass "$kind leaves a marker for the next run to discard the cache"
            else
                fail "$kind did not leave the marker ($(cat "$work/output"))"
            fi
            ;;
    esac
}
for scenario in healthy interrupted mount reset-fails unsafe pull-error pull-signal import-error import-signal clean-stop crash current current-dirty; do
    run_transfer_fixture "$scenario"
done

check_transfer_image_guard() {
    local work base file profile
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    base=$PROJECT_ROOT/mkosi.images/base/mkosi.extra/usr
    mkdir -p "$work/usr/bin" "$work/usr/libexec" "$work/usr/lib/snosi/containers"
    cp "$base/bin/snosi-stream" "$work/usr/bin/"
    cp "$base/libexec/bootc-update-stage" "$work/usr/libexec/"
    cp "$base/lib/snosi/bootc-transfer.sh" "$work/usr/lib/snosi/"
    cp "$base/lib/snosi/containers/bootc-transfer"*.conf "$UPDATE_POLICY" "$work/usr/lib/snosi/containers/"
    for file in podman bootc jq skopeo; do
        touch "$work/usr/bin/$file"
        chmod +x "$work/usr/bin/$file"
    done
    local guard=shared/outformat/image/finalize/bootc-transfer.finalize
    if BUILDROOT="$work" "$PROJECT_ROOT/$guard"; then
        pass 'image guard accepts installed transfer files'
    else
        fail 'image guard rejected a complete fixture'
    fi
    rm "$work/usr/lib/snosi/containers/bootc-transfer-storage.conf"
    if BUILDROOT="$work" "$PROJECT_ROOT/$guard" >"$work/error" 2>&1 ||
            ! grep -Fq 'missing regular file /usr/lib/snosi/containers/bootc-transfer-storage.conf' "$work/error"; then
        fail 'image guard must reject a missing storage profile'
    else
        pass 'image guard rejects a missing storage profile'
    fi
    local shared=shared/outformat/image/mkosi.conf
    for profile in "${SECURE_IMAGES[@]}"; do
        if grep -Fqx "Include=%D/$shared" "$PROJECT_ROOT/mkosi.profiles/$profile/mkosi.conf" &&
                grep -Fqx "FinalizeScripts=%D/$guard" "$PROJECT_ROOT/$shared"; then
            pass "$profile uses the suite-neutral transfer image guard"
        else
            fail "$profile is missing the transfer image guard"
        fi
    done
}
check_transfer_image_guard

# A local tag that moves between the verified pull and the staging command
# must not reach bootc at all: the cheap check refuses before any stage.
run_stager_tag_mismatch_fixture() {
    local work before locked unlocked rc operation
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' containers-storage false)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)
    printf '%s\n' "$replacement" >"$work/state/tag-id"

    run_stager "$work" "$before" "$locked" "$unlocked"
    rc=$CASE_RC

    operation=$(cat "$work/state/operation" 2>/dev/null || true)
    if [[ $rc -ne 0 ]] && grep -Fqx 'outcome=failed' "$work/run/update-check" && \
            [[ -z "$operation" ]] && \
            grep -Fq 'local tag no longer points at the verified image' "$work/output"; then
        pass "stager refuses a tag that no longer points at the verified image"
    else
        fail "stager refuses a tag that no longer points at the verified image (rc=$rc outcome=$(sed -n 's/^outcome=//p' "$work/run/update-check" 2>/dev/null) operation=${operation:-none}; output: $(<"$work/output"))"
    fi
}
run_stager_tag_mismatch_fixture

# Two stager runs must never overlap: the staged deployment is shared, and
# `--from-downloaded` unlocks whatever is staged when it runs. A run that finds
# the lock held exits 0, does nothing, and writes no check result.
run_stager_lock_fixture() {
    local work before locked unlocked rc held
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    before=$(staged_status "$old" '' containers-storage false)
    locked=$(staged_status "$old" "$manifest" containers-storage true)
    unlocked=$(staged_status "$old" "$manifest" containers-storage false)

    printf 'outcome=failed\n' >"$work/run/update-check"
    # Hold the same lock the stager takes, from this test process.
    exec {held}>"$work/run/update-stage.lock"
    flock -n "$held"
    run_stager "$work" "$before" "$locked" "$unlocked"
    rc=$CASE_RC
    exec {held}>&-

    if [[ $rc -eq 0 && $(<"$work/run/update-check") == 'outcome=failed' ]] &&
            has_result "$work/output" busy &&
            [[ ! -e $work/state/bootc-calls ]] && \
            ! grep -Fq 'pull ' "$work/state/podman-calls" 2>/dev/null && \
            grep -Fq 'not running concurrently' "$work/output"; then
        pass "a second stager run does not run while one holds the lock"
    else
        fail "a second stager run does not run while one holds the lock (rc=$rc check=$(<"$work/run/update-check"); bootc calls: $(tr '\n' '|' <"$work/state/bootc-calls" 2>/dev/null); podman calls: $(tr '\n' '|' <"$work/state/podman-calls" 2>/dev/null); output: $(<"$work/output"))"
    fi
}
run_stager_lock_fixture

run_update_status_fixture() { # live rollback version JSON, expected version, staged locked
    local work status output
    work=$(mktemp -d)
    trap 'rm -rf "$work"' RETURN
    make_stager_fixture "$work"
    status=$(staged_status "$old" "$manifest" registry "$3" |
        jq --argjson version "$1" '
            .status.rollbackQueued = true | .status.rollback.image.version = $version')
    printf 'outcome=rollback-queued\nrollback_version=stale\n' >"$work/run/update-check"
    sed -e '/^if \[\[ \$EUID /,/^fi$/d' \
        -e 's|^CHECK=.*|CHECK="$SNOSI_RUN_DIR/update-check"|' \
        "$PROJECT_ROOT/mkosi.images/base/mkosi.extra/usr/bin/snosi-update-status" >"$work/status"
    if output=$(PATH="$work/bin:$PATH" FIXTURE_STATE="$work/state" BOOTC_STATUS_BEFORE="$status" \
            SNOSI_RUN_DIR="$work/run" bash "$work/status") &&
            grep -Fqx "Previous version: $2" <<<"$output" &&
            { if [[ $3 == true ]]; then
                grep -Fqx 'Rollback:   queued — reboot to apply it.' <<<"$output" &&
                    ! grep -q '^Staged:' <<<"$output"
            else
                grep -Fqx 'Rollback:   queued, but the staged update will apply instead.' <<<"$output" &&
                    grep -q '^Staged:' <<<"$output"
            fi; }; then
        pass "status shows the live previous version ($2) and respects staged_locked=$3"
    else
        fail "status shows the live previous version ($2) and respects staged_locked=$3: $output"
    fi
}
run_update_status_fixture '"20260812120000"' '20260812120000' false
run_update_status_fixture null unknown true
run_update_status_fixture '"old\nPrevious version: injected"' unknown false

run_live_policy_proof() {
    local live_home host_policy update_policy wrong_key_policy wrong_identity_policy unsigned_policy wrong_key log
    local image policy_image workload=quay.io/libpod/alpine:latest
    local -a live_images=()
    local -a required=(podman jq openssl skopeo)
    local command

    for command in "${required[@]}"; do
        if ! command -v "$command" >/dev/null; then
            printf 'BLOCKED: live policy proof requires %s\n' "$command" >&2
            return 2
        fi
    done

    IFS=, read -r -a live_images <<<"${LIVE_IMAGES:-floe}"
    for image in "${live_images[@]}"; do
        case "$image" in
            floe|snow|snowfield|sundog) ;;
            *) printf 'BLOCKED: LIVE_IMAGES contains unsupported product %s\n' "$image" >&2; return 2 ;;
        esac
    done
    policy_image=${live_images[0]}

    live_home=$(mktemp -d)
    host_policy=$(mktemp)
    update_policy=$(mktemp)
    wrong_key_policy=$(mktemp)
    wrong_identity_policy=$(mktemp)
    unsigned_policy=$(mktemp)
    wrong_key=$(mktemp)
    log=$(mktemp)
    trap 'podman unshare rm -rf "$live_home" 2>/dev/null || true; rm -f "$host_policy" "$update_policy" "$wrong_key_policy" "$wrong_identity_policy" "$unsigned_policy" "$wrong_key" "$log"' RETURN

    mkdir -p "$live_home/.config/containers/registries.d"
    cp "$REGISTRIES_CONFIG" "$live_home/.config/containers/registries.d/frostyard.yaml"
    for image in "${live_images[@]}"; do
        if ! HOME="$live_home" skopeo inspect --no-creds \
            "docker://ghcr.io/frostyard/$image:latest" >"$log" 2>&1; then
            printf 'BLOCKED: ghcr.io/frostyard/%s:latest is not anonymously accessible\n' \
                "$image" >&2
            return 2
        fi
    done
    # Two policies stand in for the two shipped ones: the system policy (via
    # a HOME dotfile) and the strict update policy the stager names.
    jq --arg key "$PROJECT_ROOT/cosign.pub" '
        (.transports.docker[][] | select(.type == "sigstoreSigned").keyPath) = $key
    ' "$POLICY" >"$host_policy"
    jq --arg key "$PROJECT_ROOT/cosign.pub" '
        (.transports.docker[][] | select(.type == "sigstoreSigned").keyPath) = $key
    ' "$UPDATE_POLICY" >"$update_policy"
    cp "$host_policy" "$live_home/.config/containers/policy.json"
    openssl ecparam -name prime256v1 -genkey -noout | \
        openssl ec -pubout >"$wrong_key"
    jq --arg key "$wrong_key" '
        (.transports.docker[][] | select(.type == "sigstoreSigned").keyPath) = $key
    ' "$UPDATE_POLICY" >"$wrong_key_policy"
    jq --arg key "$PROJECT_ROOT/cosign.pub" '
        {default: [{type: "reject"}], transports: {docker: {"docker.io/library/busybox": [{type: "sigstoreSigned", keyPath: $key, signedIdentity: {type: "matchRepository"}}]}}}
    ' "$UPDATE_POLICY" >"$unsigned_policy"
    jq --arg key "$PROJECT_ROOT/cosign.pub" \
        --arg scope "ghcr.io/frostyard/$policy_image" '
        {default: [{type: "reject"}], transports: {docker: {($scope): [{type: "sigstoreSigned", keyPath: $key, signedIdentity: {type: "exactRepository", dockerRepository: "ghcr.io/frostyard/snow"}}]}}}
    ' "$UPDATE_POLICY" >"$wrong_identity_policy"

    expect_policy_accept() { # description policy image
        cp "$2" "$live_home/.config/containers/policy.json"
        if HOME="$live_home" podman pull "$3" >"$log" 2>&1; then
            pass "$1"
        else
            fail "$1 (unexpected rejection: $(<"$log"))"
        fi
    }

    expect_policy_rejection() { # description policy image
        cp "$2" "$live_home/.config/containers/policy.json"
        if HOME="$live_home" podman pull "$3" >"$log" 2>&1; then
            fail "$1"
        elif grep -Eiq 'signature.*(required|invalid|not accepted)|Source image rejected|policy.*reject' "$log"; then
            pass "$1"
        else
            fail "$1 (missing policy/signature diagnostic: $(<"$log"))"
        fi
    }

    for image in "${live_images[@]}"; do
        expect_policy_accept \
            "live Cosign v2.6.1 signature for ghcr.io/frostyard/$image is accepted by the system policy" \
            "$host_policy" "ghcr.io/frostyard/$image:latest"
        expect_policy_accept \
            "live Cosign v2.6.1 signature for ghcr.io/frostyard/$image is accepted by the update policy" \
            "$update_policy" "ghcr.io/frostyard/$image:latest"
        if HOME="$live_home" skopeo inspect "containers-storage:ghcr.io/frostyard/$image:latest" >/dev/null 2>&1; then
            pass "policy-verified ghcr.io/frostyard/$image is consumable from containers-storage"
        else
            fail "policy-verified ghcr.io/frostyard/$image is consumable from containers-storage"
        fi
    done

    # Rejections first: a pull of an image already in storage still runs the
    # policy, but a fresh store keeps the proof independent of that.
    expect_policy_rejection "an arbitrary workload image is rejected by the update policy" \
        "$update_policy" "$workload"
    # The stager's mechanism: --signature-policy wins over a permissive
    # dotfile policy of the calling account (ADR-0025).
    cp "$host_policy" "$live_home/.config/containers/policy.json"
    if HOME="$live_home" podman pull --signature-policy "$update_policy" "$workload" >"$log" 2>&1; then
        fail "--signature-policy overrides a permissive dotfile policy"
    elif grep -Eiq 'Source image rejected|policy.*reject' "$log"; then
        pass "--signature-policy overrides a permissive dotfile policy"
    else
        fail "--signature-policy overrides a permissive dotfile policy (missing policy diagnostic: $(<"$log"))"
    fi
    expect_policy_rejection "scoped unsigned image is rejected" "$unsigned_policy" docker.io/library/busybox:latest
    expect_policy_accept "an arbitrary workload image pulls under the system policy" \
        "$host_policy" "$workload"
    expect_policy_rejection "wrong Cosign key is rejected" "$wrong_key_policy" "ghcr.io/frostyard/$policy_image:latest"
    expect_policy_rejection "signature repository identity mismatch is rejected" "$wrong_identity_policy" "ghcr.io/frostyard/$policy_image:latest"
}

if [[ "${RUN_LIVE:-0}" == "1" ]]; then
    run_live_policy_proof || {
        status=$?
        (( status == 2 )) && exit 2
        exit "$status"
    }
else
    printf 'note: set RUN_LIVE=1 to verify published Cosign v2.6.1 signatures with Podman\n'
fi

if (( failures > 0 )); then
    exit 1
fi
