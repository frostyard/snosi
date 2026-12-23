#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Orchestrator for bootc update-sequence integration tests
# (docs/plans/2026-07-03-bootc-update-validation-plan.md, Phases 1-3).
#
# Installs <install-ref> to a virtual disk via bootc, boots it in QEMU,
# writes persistence markers, then for each <hop-ref> runs `bootc switch`
# in the guest, reboots, and verifies deployment digests plus the full
# persistence matrix.
#
# Usage: ./test/bootc-update-test.sh <install-ref> <hop-ref> [<hop-ref>...]
#
# Example:
#   sudo ./test/bootc-update-test.sh \
#       ghcr.io/frostyard/snow:20260702011235 \
#       ghcr.io/frostyard/snow:20260703151145
#
# Environment:
#   DISK_SIZE (default 20G — multiple deployments need headroom)
#   INJECT_HOSTKEYS=1  Pre-generate SSH host keys on the installed disk.
#                      Workaround for images published before the
#                      sshd-keygen fix (#343); harmless but unnecessary after.
#   KEEP_VM=1          Skip cleanup (leave VM running for inspection).
#   HOP_TRANSPORT=containers-storage
#                      Pull hop images via podman in the guest and switch
#                      from local storage. Workaround for the bootc 1.16.2
#                      registry-transport pull failure ("unexpected EOF
#                      reading tar entry"); default is registry.
#   ROLLBACK=1         After the final hop, run the rollback phase: bootc
#                      rollback, reboot, verify slots swapped and /var+/etc
#                      persistence held.
#   CONTAINERS_POLICY_SOURCE=<dir>
#                      Replace the installed fixture's policy.json and
#                      registries.d/frostyard.yaml before update hops. This is
#                      for testing an unbuilt policy change in a real bootc VM.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Defaults must be set BEFORE sourcing lib/vm.sh — it snapshots DISK_SIZE
# with a 10G fallback at source time. Updates pull whole images into the
# guest's /var, so the default install-test size is far too small here.
: "${DISK_SIZE:=20G}"
: "${INJECT_HOSTKEYS:=0}"
: "${KEEP_VM:=0}"
: "${HOP_TRANSPORT:=registry}"
: "${ROLLBACK:=0}"
: "${CONTAINERS_POLICY_SOURCE:=}"

# shellcheck source=test/lib/ssh.sh
source "$SCRIPT_DIR/lib/ssh.sh"
# shellcheck source=test/lib/vm.sh
source "$SCRIPT_DIR/lib/vm.sh"

WORK_DIR=""

usage() {
    echo "Usage: $0 <install-ref> <hop-ref> [<hop-ref>...]" >&2
    echo "  Refs are registry references (e.g. ghcr.io/frostyard/snow:<tag>)." >&2
    exit 1
}

# shellcheck disable=SC2329
cleanup() {
    if [[ "$KEEP_VM" == "1" ]]; then
        echo "KEEP_VM=1: leaving VM (PID ${QEMU_PID:-?}) and $WORK_DIR in place"
        return
    fi
    echo ""
    echo "=== Cleanup ==="
    if [[ -n "$WORK_DIR" ]] && mountpoint -q "$WORK_DIR/mnt" 2>/dev/null; then
        umount "$WORK_DIR/mnt" || true
    fi
    if [[ -n "${loop:-}" ]]; then
        losetup -d "$loop" 2>/dev/null || true
    fi
    vm_cleanup
    if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] && ! mountpoint -q "$WORK_DIR/mnt" 2>/dev/null; then
        rm -rf "$WORK_DIR"
        echo "Removed temp directory: $WORK_DIR"
    fi
}

# digest_of <registry-ref> - resolve a ref to its manifest digest (host-side,
# independent of the guest, so guest-reported digests are cross-checked).
digest_of() {
    skopeo inspect --format '{{.Digest}}' "docker://$1"
}

# guest_status_digest <staged|booted|rollback> - image digest of a deployment
# slot as reported by bootc inside the guest ("null" if the slot is empty).
guest_status_digest() {
    vm_ssh "bootc status --format json" | jq -r ".status.$1.image.imageDigest // \"null\""
}

# run_guest_script <local-path> - copy a script plus helpers into the guest
# and execute it. Returns the script's exit code.
run_guest_script() {
    local script="$1"
    local name
    name="$(basename "$script")"
    vm_ssh "mkdir -p /tmp/test-lib"
    scp "${SSH_OPTS[@]}" -i "$SSH_KEY" -P "$SSH_PORT" \
        "$SCRIPT_DIR/lib/helpers.sh" root@localhost:/tmp/test-lib/helpers.sh
    scp "${SSH_OPTS[@]}" -i "$SSH_KEY" -P "$SSH_PORT" \
        "$script" root@localhost:"/tmp/$name"
    vm_ssh "TEST_LIB_DIR=/tmp/test-lib bash /tmp/$name"
}

# reboot_guest - reboot the VM and wait for SSH to drop and come back.
# QEMU stays up across a guest reboot; only sshd goes away.
reboot_guest() {
    echo "Rebooting guest..."
    vm_ssh "systemctl reboot" || true
    # Wait for the old system to actually go down before polling for the new
    # one, otherwise wait_for_ssh can succeed against the pre-reboot sshd.
    local down_deadline=$((SECONDS + 120))
    while (( SECONDS < down_deadline )); do
        vm_ssh -o ConnectTimeout=2 true 2>/dev/null || break
        sleep 2
    done
    wait_for_ssh
}

# --- Argument parsing ---
[[ $# -ge 2 ]] || usage
INSTALL_REF="$1"
shift
HOP_REFS=("$@")

[[ $EUID -eq 0 ]] || { echo "Error: must run as root (bootc install needs the root user namespace)" >&2; exit 1; }

# Fail fast if the SSH forward port is taken (e.g. a leftover KEEP_VM guest);
# otherwise QEMU errors only after a full image pull + install.
port_rc=0
ssh_port_state "$SSH_PORT" || port_rc=$?
if [[ $port_rc -eq 1 ]]; then
    echo "Error: port ${SSH_PORT} is already in use (stale VM? set SSH_PORT to override)" >&2
    exit 1
elif [[ $port_rc -ne 0 ]]; then
    echo "Error: cannot determine whether port ${SSH_PORT} is free (ss failed)" >&2
    exit 1
fi

trap cleanup EXIT

# Real disk, not tmpfs: hop images are pulled into the guest's /var.
WORK_DIR=$(mktemp -d /var/tmp/bootc-update-test.XXXXXX)
echo "Temp directory: $WORK_DIR"

# ---------------------------------------------------------------
echo ""
echo "=== Step 1: Pull and install $INSTALL_REF ==="
load_image "$INSTALL_REF"
ssh_keygen "$WORK_DIR"
create_disk "$WORK_DIR/disk.raw"
install_to_disk "$WORK_DIR/disk.raw"

# ---------------------------------------------------------------
echo ""
echo "=== Step 2: Inject SSH access ==="
loop=$(losetup --find --show --partscan "$WORK_DIR/disk.raw")
mkdir -p "$WORK_DIR/mnt"
mount "${loop}p3" "$WORK_DIR/mnt"

ssh_dir="$WORK_DIR/mnt/state/os/default/var/roothome/.ssh"
mkdir -p "$ssh_dir"
cp "${SSH_KEY}.pub" "$ssh_dir/authorized_keys"
chmod 700 "$ssh_dir"
chmod 600 "$ssh_dir/authorized_keys"

if [[ "$INJECT_HOSTKEYS" == "1" ]]; then
    # Pre-#343 images never generate host keys (sshd-keygen is gated on
    # ConditionFirstBoot, which empty machine-id never satisfies).
    deploy_dir=$(find "$WORK_DIR/mnt/state/deploy" -mindepth 1 -maxdepth 1 -type d | head -1)
    ssh-keygen -A -f "$deploy_dir"
    echo "Injected SSH host keys into $deploy_dir/etc/ssh"
fi

umount "$WORK_DIR/mnt"
losetup -d "$loop"
loop=""

# ---------------------------------------------------------------
echo ""
echo "=== Step 3: Boot and baseline ==="
vm_start "$DISK_IMAGE"
wait_for_ssh

# NOTE: bootc installed from local containers-storage (the podman run path)
# records the STORAGE image digest, not the registry manifest digest, so the
# baseline asserts the image NAME. Digest continuity is asserted per hop:
# staged digest (recorded before reboot) must become the booted digest, and
# the previously booted digest must land in the rollback slot.
booted_name=$(vm_ssh "bootc status --format json" | jq -r '.status.booted.image.image.image // "null"')
booted=$(guest_status_digest booted)
echo "Installed: $INSTALL_REF"
echo "  booted image:  $booted_name"
echo "  booted digest: $booted (storage digest; registry manifest: $(digest_of "$INSTALL_REF"))"
[[ "$booted_name" == "$INSTALL_REF" ]] || { echo "FATAL: booted image name does not match installed ref" >&2; exit 1; }

echo ""
echo "=== Step 4: Write persistence markers ==="
run_guest_script "$SCRIPT_DIR/update-tests/persistence-write.sh"

if [[ -n "$CONTAINERS_POLICY_SOURCE" ]]; then
    policy_source="$CONTAINERS_POLICY_SOURCE/policy.json"
    registries_source="$CONTAINERS_POLICY_SOURCE/registries.d/frostyard.yaml"
    [[ -f "$policy_source" && -f "$registries_source" ]] || {
        echo "FATAL: CONTAINERS_POLICY_SOURCE must contain policy.json and registries.d/frostyard.yaml" >&2
        exit 1
    }
    echo "Installing supplied containers policy into disposable guest fixture"
    vm_ssh "mkdir -p /etc/containers/registries.d"
    scp "${SSH_OPTS[@]}" -i "$SSH_KEY" -P "$SSH_PORT" "$policy_source" root@localhost:/etc/containers/policy.json
    scp "${SSH_OPTS[@]}" -i "$SSH_KEY" -P "$SSH_PORT" "$registries_source" root@localhost:/etc/containers/registries.d/frostyard.yaml
fi

# ---------------------------------------------------------------
declare -a hop_names=()
declare -a hop_results=()
prev_booted="$booted"
overall=0

hop_num=0
for ref in "${HOP_REFS[@]}"; do
    hop_num=$((hop_num + 1))
    echo ""
    echo "=== Hop $hop_num: bootc switch $ref ==="
    registry_digest=$(digest_of "$ref")
    echo "Registry manifest digest: $registry_digest"

    if [[ "$HOP_TRANSPORT" == "containers-storage" ]]; then
        # Workaround for the bootc 1.16.2 registry-transport pull failure
        # ("unexpected EOF reading tar entry"): pull via podman in the guest,
        # then switch from local storage. Same staging/finalize machinery;
        # only the transfer path differs.
        vm_ssh "podman pull --quiet $ref >/dev/null"
        vm_ssh "bootc switch --quiet --transport containers-storage $ref"
    else
        vm_ssh "bootc switch --quiet $ref"
    fi

    staged=$(guest_status_digest staged)
    staged_name=$(vm_ssh "bootc status --format json" | jq -r '.status.staged.image.image.image // "null"')
    echo "Staged: $staged_name @ $staged"
    if [[ "$staged_name" != "$ref" || "$staged" == "null" ]]; then
        echo "FATAL: staged deployment does not match $ref" >&2
        exit 1
    fi
    if [[ "$staged" != "$registry_digest" ]]; then
        echo "note: staged digest differs from registry manifest digest (transport-dependent; continuity is asserted via staged->booted instead)"
    fi

    reboot_guest

    booted=$(guest_status_digest booted)
    rollback=$(guest_status_digest rollback)
    echo "Booted digest:   $booted (expected staged $staged)"
    echo "Rollback digest: $rollback (expected previous booted $prev_booted)"

    hop_rc=0
    [[ "$booted" == "$staged" ]] || { echo "not ok - booted deployment is the one that was staged"; hop_rc=1; }
    [[ "$rollback" == "$prev_booted" ]] || { echo "not ok - rollback slot holds previous deployment"; hop_rc=1; }

    echo ""
    echo "--- Persistence verification after hop $hop_num ---"
    set +e
    run_guest_script "$SCRIPT_DIR/update-tests/persistence-verify.sh"
    verify_rc=$?
    set -e
    hop_rc=$((hop_rc + verify_rc))

    echo "--- System health after hop $hop_num ---"
    set +e
    vm_ssh "systemctl is-system-running --wait"
    health_rc=$?
    vm_ssh "systemctl --failed --no-legend"
    set -e
    if [[ $health_rc -ne 0 ]]; then
        echo "not ok - system is not in 'running' state after hop"
        hop_rc=$((hop_rc + 1))
    fi

    hop_names+=("hop-$hop_num -> $ref")
    hop_results+=("$hop_rc")
    [[ $hop_rc -eq 0 ]] || overall=1
    prev_booted="$booted"
done

# ---------------------------------------------------------------
# Rollback phase (plan Phase 4): roll back from the final hop, verify the
# previous deployment boots, that the slots swapped, that /var data written
# on the rolled-back-from deployment persists, and the persistence matrix.
if [[ "$ROLLBACK" == "1" ]]; then
    echo ""
    echo "=== Rollback phase ==="
    vm_ssh "echo rollback-marker > /var/persist-test/written-on-final.txt"

    pre_rb_booted=$(guest_status_digest booted)
    pre_rb_rollback=$(guest_status_digest rollback)
    echo "Rolling back from $pre_rb_booted to $pre_rb_rollback"

    vm_ssh "bootc rollback"
    reboot_guest

    booted=$(guest_status_digest booted)
    rollback=$(guest_status_digest rollback)
    echo "Booted digest:   $booted (expected $pre_rb_rollback)"
    echo "Rollback digest: $rollback (expected $pre_rb_booted)"

    rb_rc=0
    if [[ "$booted" == "$pre_rb_rollback" ]]; then
        echo "ok - rollback booted the previous deployment"
    else
        echo "not ok - rollback booted the previous deployment"
        rb_rc=$((rb_rc + 1))
    fi
    if [[ "$rollback" == "$pre_rb_booted" ]]; then
        echo "ok - rollback slot holds the rolled-back-from deployment"
    else
        echo "not ok - rollback slot holds the rolled-back-from deployment"
        rb_rc=$((rb_rc + 1))
    fi
    if vm_ssh "grep -qx rollback-marker /var/persist-test/written-on-final.txt"; then
        echo "ok - /var data written on rolled-back-from deployment persists"
    else
        echo "not ok - /var data written on rolled-back-from deployment persists"
        rb_rc=$((rb_rc + 1))
    fi

    echo ""
    echo "--- Persistence verification after rollback ---"
    set +e
    run_guest_script "$SCRIPT_DIR/update-tests/persistence-verify.sh"
    verify_rc=$?
    vm_ssh "systemctl is-system-running --wait"
    health_rc=$?
    set -e
    rb_rc=$((rb_rc + verify_rc))
    if [[ $health_rc -ne 0 ]]; then
        echo "not ok - system is not in 'running' state after rollback"
        rb_rc=$((rb_rc + 1))
    fi

    hop_names+=("rollback -> $pre_rb_rollback")
    hop_results+=("$rb_rc")
    [[ $rb_rc -eq 0 ]] || overall=1
fi

# ---------------------------------------------------------------
echo ""
echo "========================================"
echo "        UPDATE TEST SUMMARY"
echo "========================================"
echo "  install: $INSTALL_REF"
for i in "${!hop_names[@]}"; do
    if [[ "${hop_results[$i]}" -eq 0 ]]; then
        printf "  %-60s PASS\n" "${hop_names[$i]}"
    else
        printf "  %-60s FAIL (%s)\n" "${hop_names[$i]}" "${hop_results[$i]}"
    fi
done
echo "========================================"
exit "$overall"
