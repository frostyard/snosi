#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Package a rootfs directory into an OCI container image using buildah.
#
# Uses buildah mount + cp -a + commit to preserve ALL file metadata:
# SUID/SGID bits, xattrs, file capabilities, ACLs, hardlinks, ownership.
# This bypasses buildah copy/COPY which has a known SUID-dropping bug.
#
# Usage: buildah-package.sh <rootfs-dir> <image-ref> [label=value ...]
#
# The value of a caller label org.opencontainers.image.version is also written
# as the OCI manifest annotation of the same key, because bootc reads the
# image version from the manifest annotation, not from the config label
# (frostyard/snosi#1125). That value must equal IMAGE_VERSION in the rootfs
# /usr/lib/os-release; the check is skipped only for test fixtures without
# os-release and for local callers that pass no version label.
#
# Examples:
#   buildah-package.sh output/snow localhost/snow:latest
#   buildah-package.sh output/snow ghcr.io/frostyard/snow:v1 \
#       org.opencontainers.image.version=v1 \
#       org.opencontainers.image.description="Snow Linux OS Image"
set -euo pipefail

ROOTFS_DIR="$1"
IMAGE_REF="$2"
shift 2

[[ -d "$ROOTFS_DIR" ]] || { echo "Error: rootfs directory does not exist: $ROOTFS_DIR" >&2; exit 1; }

readonly VERSION_ANNOTATION_KEY="org.opencontainers.image.version"
VERSION_ANNOTATION_VALUE=""
for argument in "$@"; do
    [[ $argument != "$VERSION_ANNOTATION_KEY="* ]] ||
        VERSION_ANNOTATION_VALUE=${argument#"$VERSION_ANNOTATION_KEY="}
done
if [[ -n $VERSION_ANNOTATION_VALUE && -f "$ROOTFS_DIR/usr/lib/os-release" ]]; then
    image_version=$(sed -n 's/^IMAGE_VERSION=//p' "$ROOTFS_DIR/usr/lib/os-release" | tail -n 1)
    if [[ -z $image_version ]]; then
        echo "Error: os-release has no IMAGE_VERSION: $ROOTFS_DIR/usr/lib/os-release" >&2
        exit 1
    fi
    case $image_version in
        \"*\") image_version=${image_version#\"}; image_version=${image_version%\"} ;;
        \'*\') image_version=${image_version#\'}; image_version=${image_version%\'} ;;
    esac
    if [[ $image_version != "$VERSION_ANNOTATION_VALUE" ]]; then
        printf 'Error: image version label %s differs from os-release IMAGE_VERSION %s\n' \
            "$VERSION_ANNOTATION_VALUE" "$image_version" >&2
        exit 1
    fi
fi

probe_rootfs_bootc_version() ( # rootfs
    local root=$1 proc="$1/proc" mounted=0 output status

    # shellcheck disable=SC2329 # Invoked by the helper subshell's EXIT trap.
    cleanup_proc() {
        local exit_status=$?
        trap - EXIT
        if [[ $mounted -eq 1 ]] && ! umount "$proc"; then
            echo "Error: failed to unmount rootfs proc: $proc" >&2
            exit_status=1
        fi
        exit "$exit_status"
    }

    [[ -d $proc ]] || {
        echo "Error: rootfs proc directory is missing: $proc" >&2
        exit 1
    }
    if mountpoint -q "$proc"; then
        echo "Error: rootfs proc is already mounted: $proc" >&2
        exit 1
    fi

    trap cleanup_proc EXIT
    mount --bind /proc "$proc" || {
        echo "Error: failed to bind host proc into rootfs: $proc" >&2
        exit 1
    }
    mounted=1

    set +e
    output=$(chroot "$root" /usr/bin/bootc --version 2>&1)
    status=$?
    set -e
    if [[ $status -ne 0 ]]; then
        printf 'Error: rootfs bootc execution failed:\n%s\n' "$output" >&2
        exit 1
    fi
    [[ $output == "bootc $BOOTC_SECURE_VERSION" ]] || {
        printf 'Error: expected bootc %s, observed %s\n' \
            "$BOOTC_SECURE_VERSION" "$output" >&2
        exit 1
    }
)

# The rootfs must be of the selected suite: a forky contract must never sign a
# trixie rootfs, nor the reverse. Parse os-release; never source it.
check_rootfs_suite() { # rootfs suite
    local os_release="$1/usr/lib/os-release" suite=$2 codename

    [[ -f $os_release && ! -L $os_release ]] || {
        echo "Error: rootfs os-release is missing or not a regular file: $os_release" >&2
        exit 1
    }
    codename=$(sed -n 's/^VERSION_CODENAME=//p' "$os_release" | tail -n 1)
    case $codename in
        \"*\") codename=${codename#\"}; codename=${codename%\"} ;;
        \'*\') codename=${codename#\'}; codename=${codename%\'} ;;
    esac
    [[ $codename == "$suite" ]] || {
        printf 'Error: rootfs VERSION_CODENAME %s differs from SNOSI_BOOTC_SECURE_SUITE %s\n' \
            "${codename:-<none>}" "$suite" >&2
        exit 1
    }
}

readonly SECURE_CAPABLE_LABEL="io.snosi.bootc.secureboot-capable=true"
readonly SECURE_INCAPABLE_LABEL="io.snosi.bootc.secureboot-capable=false"
readonly UNLOCK_LAYOUT_LABEL="io.snosi.bootc.unlock-layout"
SECURE_ASSEMBLY_LABEL=""
first_image=""
final_container=""
final_mount=""
final_image_committed=0
secure_complete=0
cleanup_secure() {
    local status=$?
    set +e
    [[ -z "$final_mount" ]] || buildah umount "$final_container" >/dev/null 2>&1
    [[ -z "$final_container" ]] || buildah rm "$final_container" >/dev/null 2>&1
    [[ -z "$first_image" ]] || buildah rmi "$first_image" >/dev/null 2>&1
    [[ $secure_complete -eq 1 || $final_image_committed -eq 0 ]] || buildah rmi "$IMAGE_REF" >/dev/null 2>&1
    [[ $secure_complete -eq 1 ]] || "$ASSEMBLER" --remove-injected "$ROOTFS_DIR" >/dev/null 2>&1
    return "$status"
}
if [[ ${SNOSI_BOOTC_SECURE:-0} == 1 ]]; then
    : "${SNOSI_BOOTC_MOK_KEY:?SNOSI_BOOTC_MOK_KEY is required for secure assembly}"
    : "${SNOSI_BOOTC_MOK_CERT:?SNOSI_BOOTC_MOK_CERT is required for secure assembly}"
    : "${SNOSI_BOOTC_PCR_KEY:?SNOSI_BOOTC_PCR_KEY is required for secure assembly}"
    : "${SNOSI_BOOTC_PCR_CERT:?SNOSI_BOOTC_PCR_CERT is required for secure assembly}"
    ASSEMBLER="$(dirname "${BASH_SOURCE[0]}")/../../bootc-secure/assemble-uki.sh"
    COMPATIBILITY_HELPER="$(dirname "${BASH_SOURCE[0]}")/../../bootc-secure/compatibility.sh"
    [[ -r $COMPATIBILITY_HELPER ]] || {
        echo "Error: bootc secure compatibility helper is unavailable" >&2; exit 1;
    }
    # shellcheck source=shared/bootc-secure/compatibility.sh
    source "$COMPATIBILITY_HELPER"
    # SNOSI_BOOTC_SECURE_SUITE selects the suite's contract (ADR-0038); unset is
    # trixie. The assembler inherits the same environment and loads the same one.
    secure_suite=$(snosi_bootc_secure_suite) || exit 1
    secure_contract=$(snosi_bootc_secure_contract_path \
        "$(dirname "${BASH_SOURCE[0]}")/../../..") || exit 1
    snosi_bootc_secure_load_compatibility "$secure_contract" || exit 1
    SECURE_ASSEMBLY_LABEL="io.snosi.bootc.secureboot-assembly=$BOOTC_SECURE_ASSEMBLY_COMPATIBILITY"
    case ${SNOSI_BOOTC_SECURE_TEST_HOOKS:-0} in
        0)
            [[ -z ${SNOSI_BOOTC_SECURE_TEST_ASSEMBLER:-} ]] || {
                echo "Error: secure test assembler requires SNOSI_BOOTC_SECURE_TEST_HOOKS=1" >&2; exit 1;
            }
            ;;
        1)
            : "${SNOSI_BOOTC_SECURE_TEST_ASSEMBLER:?secure test assembler is required when test hooks are enabled}"
            ASSEMBLER="$SNOSI_BOOTC_SECURE_TEST_ASSEMBLER"
            ;;
        *)
            echo "Error: SNOSI_BOOTC_SECURE_TEST_HOOKS must be 0 or 1" >&2; exit 1;
            ;;
    esac
    [[ -x "$ASSEMBLER" ]] || {
        echo "Error: bootc secure assembler is unavailable" >&2; exit 1;
    }
    CHUNKER="$(dirname "${BASH_SOURCE[0]}")/chunkah-package.sh"
    [[ -r $CHUNKER ]] || { echo "Error: chunkah packager is unavailable" >&2; exit 1; }
    # shellcheck source=shared/outformat/image/chunkah-package.sh
    source "$CHUNKER"
    DIGEST_PROBE="$(dirname "${BASH_SOURCE[0]}")/../../bootc-secure/storage-digest-probe.sh"
    [[ -r $DIGEST_PROBE ]] || { echo "Error: storage digest probe is unavailable" >&2; exit 1; }
    # shellcheck source=shared/bootc-secure/storage-digest-probe.sh
    source "$DIGEST_PROBE"
    : "${SOURCE_DATE_EPOCH:?SOURCE_DATE_EPOCH is required for secure chunking}"
    check_rootfs_suite "$ROOTFS_DIR" "$secure_suite"
    probe_rootfs_bootc_version "$ROOTFS_DIR"
    trap cleanup_secure EXIT
    # The reconciler's signed source must be in the pristine first OCI pass:
    # adding it after the storage digest would change the composefs identity.
    "$ASSEMBLER" --prepare-systemd-boot-source "$ROOTFS_DIR" \
        "$SNOSI_BOOTC_MOK_KEY" "$SNOSI_BOOTC_MOK_CERT"
    first_image="localhost/snosi-bootc-secure-first-$$"
    SNOSI_BOOTC_SECURE=0 "$0" "$ROOTFS_DIR" "$first_image" "$@"
    chunk_image "$first_image" "$SOURCE_DATE_EPOCH" "${MAX_LAYERS:-128}" || {
        echo "Error: secure chunkah packaging failed" >&2
        exit 1
    }
    digest=$(snosi_storage_composefs_digest "$first_image")
    [[ $digest =~ ^[[:xdigit:]]{128}$ ]] || { echo "Error: unsupported bootc storage-digest interface" >&2; exit 1; }
    SNOSI_BOOTC_SECURE_COMPOSEFS_DIGEST="$digest" SNOSI_BOOTC_SECURE_BOOTC_VERSION="$BOOTC_SECURE_VERSION" \
        SNOSI_BOOTC_SECURE_UKIFY_IMAGE="$first_image" \
        SNOSI_BOOTC_PREVIOUS_PCR_KEY="${SNOSI_BOOTC_PREVIOUS_PCR_KEY:-}" \
        "$ASSEMBLER" "$ROOTFS_DIR" \
        "$SNOSI_BOOTC_MOK_KEY" "$SNOSI_BOOTC_MOK_CERT" "$SNOSI_BOOTC_PCR_KEY" "$SNOSI_BOOTC_PCR_CERT" \
        "${SNOSI_BOOTC_PREVIOUS_PCR_CERT:-}"
    final_container=$(buildah from "$first_image")
    final_mount=$(buildah mount "$final_container")
    mkdir -p "$final_mount/boot"
    cp -a "$ROOTFS_DIR/boot/." "$final_mount/boot/"
    buildah umount "$final_container"
    final_mount=""
    buildah config --label "$SECURE_CAPABLE_LABEL" "$final_container"
    buildah config --label "$SECURE_ASSEMBLY_LABEL" "$final_container"
    # mkosi writes this marker only after checking the actual dracut output;
    # the assembler verifies that exact initrd is inside the signed UKI.
    if [[ -s "$ROOTFS_DIR/usr/lib/snosi/unlock-layout-v1" ]]; then
        buildah config --label "$UNLOCK_LAYOUT_LABEL=1" "$final_container"
    fi
    if [[ -n $VERSION_ANNOTATION_VALUE ]]; then
        buildah config --annotation "$VERSION_ANNOTATION_KEY=$VERSION_ANNOTATION_VALUE" "$final_container"
    fi
    buildah commit "$final_container" "$IMAGE_REF"
    buildah rm "$final_container"
    final_container=""
    final_image_committed=1
    published_digest=$(snosi_storage_composefs_digest "$IMAGE_REF")
    [[ $published_digest =~ ^[[:xdigit:]]{128}$ ]] || { echo "Error: unsupported bootc storage-digest interface" >&2; exit 1; }
    [[ "$digest" == "$published_digest" ]] || { echo "Error: /boot overlay changed OCI composefs digest" >&2; exit 1; }
    "$ASSEMBLER" --scan-image "$IMAGE_REF" "$SNOSI_BOOTC_MOK_KEY" "$SNOSI_BOOTC_PCR_KEY" \
        "${SNOSI_BOOTC_PREVIOUS_PCR_KEY:-}"
    secure_complete=1
    echo "=== Image packaged: $IMAGE_REF ==="
    exit 0
fi

echo "=== Packaging rootfs into OCI image ==="
echo "  rootfs: $ROOTFS_DIR"
echo "  image:  $IMAGE_REF"

# Create empty container
container=$(buildah from scratch)

# Mount and copy rootfs preserving all metadata
mountpoint=$(buildah mount "$container")
cp -a "$ROOTFS_DIR"/. "$mountpoint"/
buildah umount "$container"

# Apply standard bootc labels
buildah config \
    --label "containers.bootc=1" \
    --label "org.opencontainers.image.vendor=frostyard" \
    "$container"

# Apply additional labels passed as arguments
for label in "$@"; do
    [[ ${label%%=*} != "$UNLOCK_LAYOUT_LABEL" ]] || {
        echo "Error: $UNLOCK_LAYOUT_LABEL is reserved by secure assembly" >&2
        exit 1
    }
    buildah config --label "$label" "$container"
done

# bootc reads the image version from the manifest annotation (snosi#1125).
if [[ -n $VERSION_ANNOTATION_VALUE ]]; then
    buildah config --annotation "$VERSION_ANNOTATION_KEY=$VERSION_ANNOTATION_VALUE" "$container"
fi

# Trusted labels are applied last so caller labels cannot downgrade or forge them.
buildah config --label "$SECURE_INCAPABLE_LABEL" "$container"

# Commit to image
buildah commit "$container" "$IMAGE_REF"
buildah rm "$container"
final_image_committed=1
secure_complete=1

echo "=== Image packaged: $IMAGE_REF ==="
