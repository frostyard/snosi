#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Verify a signed immutable secure image before any mutable-tag promotion.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
POLICY="$ROOT_DIR/shared/bootc-secure/tree/usr/lib/snosi/containers/bootc-policy.json"
REGISTRIES="$ROOT_DIR/shared/bootc-secure/tree/etc/containers/registries.d/frostyard.yaml"
# shellcheck source=test/lib/bootc-secure-assertions.sh
source "$ROOT_DIR/test/lib/bootc-secure-assertions.sh"
# shellcheck source=shared/bootc-secure/compatibility.sh
source "$ROOT_DIR/shared/bootc-secure/compatibility.sh"
# SNOSI_BOOTC_SECURE_SUITE selects the contract and the tag form (ADR-0038).
CONTRACT=$(snosi_bootc_secure_contract_path "$ROOT_DIR") || exit 2
snosi_bootc_secure_load_compatibility "$CONTRACT"

if [[ $# -ne 5 ]]; then
    printf 'usage: %s IMAGE VERSION_TAG EXPECTED_DIGEST LOCAL_REF AUTH_FILE\n' "${0##*/}" >&2
    exit 2
fi

IMAGE=$1
VERSION_TAG=$2
EXPECTED_DIGEST=$3
LOCAL_REF=$4
AUTH_FILE=$5

if [[ ! -f $AUTH_FILE ]]; then
    printf 'source registry auth file is not a regular file\n' >&2
    exit 2
fi
if [[ ${AUTH_FILE##*/} != config.json ]]; then
    printf 'source registry auth file must be named config.json\n' >&2
    exit 2
fi

if ! valid_published_image "$IMAGE"; then
    printf 'invalid secure image reference\n' >&2
    exit 2
fi

IMAGE_NAME=${IMAGE##*/}
if ! snosi_bootc_secure_valid_version_tag "$VERSION_TAG" ||
        ! valid_published_digest "$EXPECTED_DIGEST"; then
    printf 'invalid secure image reference\n' >&2
    exit 2
fi

if [[ ! $LOCAL_REF =~ ^localhost/snosi-verified-${IMAGE_NAME}:${VERSION_TAG}$ ]]; then
    printf 'invalid local verification reference\n' >&2
    exit 2
fi

inspection=$(skopeo inspect --authfile "$AUTH_FILE" \
    "docker://$IMAGE@$EXPECTED_DIGEST")
jq -e --arg digest "$EXPECTED_DIGEST" \
    --arg compatibility "$BOOTC_SECURE_ASSEMBLY_COMPATIBILITY" '
    .Digest == $digest and
    .Labels["io.snosi.bootc.secureboot-capable"] == "true" and
    .Labels["io.snosi.bootc.secureboot-assembly"] == $compatibility
' <<<"$inspection" >/dev/null

tag_digest=$(skopeo inspect --authfile "$AUTH_FILE" --format '{{.Digest}}' \
    "docker://$IMAGE:$VERSION_TAG")
if [[ $tag_digest != "$EXPECTED_DIGEST" ]]; then
    printf 'version tag resolved to %s instead of %s\n' \
        "$tag_digest" "$EXPECTED_DIGEST" >&2
    exit 1
fi

work=$(mktemp -d)
chmod 700 "$work"
trap 'rm -rf "$work"' EXIT

jq --arg key "$ROOT_DIR/cosign.pub" '
    .transports.docker |= with_entries(.value |= map(.keyPath = $key))
' "$POLICY" >"$work/policy.json"
mkdir -p "$work/registries.d"
cp "$REGISTRIES" "$work/registries.d/frostyard.yaml"

auth_dir=$(dirname -- "$AUTH_FILE")
# --new-bundle-format=false: else Cosign 3 refuses a digest that has a certificate-signed provenance referrer.
DOCKER_CONFIG=$auth_dir cosign verify --new-bundle-format=false --key "$ROOT_DIR/cosign.pub" \
    "$IMAGE@$EXPECTED_DIGEST" >/dev/null
sudo skopeo copy --src-authfile "$AUTH_FILE" \
    --policy "$work/policy.json" --registries.d "$work/registries.d" \
    "docker://$IMAGE@$EXPECTED_DIGEST" "containers-storage:$LOCAL_REF"
