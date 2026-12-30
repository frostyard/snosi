#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Stage the network-installer ISO for publication under isos/native/v1/.
# build-iso.sh already stamps the version and sets the public basename.
# This script stages the ISO with an unsigned SHA256SUMS and writes
# publication-info.json for candidate upload, remote verification and
# signed promotion.
#
# Usage: prepare-iso-publication.sh <iso-path> <version> <dest-dir> <mkosi-manifest>
#
#   iso-path  the built ISO, e.g. output/snosi-installer_<version>_x86-64.iso
#             (shared/firn-installer/tools/build-iso.sh's
#             output). Its basename MUST already be the frozen public name
#             for the given version -- this script refuses to "publish" a
#             mis-named file rather than silently renaming it.
#   version   14-digit UTC YYYYMMDDHHMMSS (docs/native-ab-contracts.md §2),
#             must match the version embedded in iso-path's filename.
#   dest-dir  directory to write <files> into directly (no product/x86-64
#             subdirectory -- the ISO namespace is flat).
#   mkosi-manifest  package manifest from the same mkosi build as the ISO rootfs.
set -euo pipefail

usage() {
    echo "Usage: $0 <iso-path> <version> <dest-dir> <mkosi-manifest>" >&2
    exit 2
}
[[ $# -eq 4 ]] || usage

ISO_PATH="$1"
VERSION="$2"
DEST_DIR="$3"
MKOSI_MANIFEST="$4"

for command in sha256sum git jq; do
    command -v "$command" >/dev/null || { echo "Error: required command not found: $command" >&2; exit 1; }
done

[[ -f "$ISO_PATH" ]] || { echo "Error: ISO not found: $ISO_PATH" >&2; exit 1; }
[[ "$VERSION" =~ ^[0-9]{14}$ ]] || { echo "Error: version must be exactly 14 digits: $VERSION" >&2; exit 1; }

expected_name="snosi-installer_${VERSION}_x86-64.iso"
actual_name="$(basename "$ISO_PATH")"
[[ "$actual_name" == "$expected_name" ]] || {
    echo "Error: ISO filename '$actual_name' does not match the frozen public name '$expected_name' for version $VERSION (docs/native-ab-contracts.md \"Installer ISO\")" >&2
    exit 1
}

# The ISO packs the mkosi output tree. mkosi records its package manifest
# with dpkg-query against that build root, before CleanPackageMetadata=yes
# drops /var/lib/dpkg. Do not read the APT pin or the host dpkg database.
if ! firn_version=$(jq -er '
    select(.manifest_version == 1 and .config.name == "firn-installer")
    | [.packages[] | select(.type == "deb" and .name == "frostyard-firn")]
    | select(length == 1) | .[0].version
    | strings | select(test("\\A[0-9][0-9A-Za-z.+:~\\-]*\\z"))
' "$MKOSI_MANIFEST"); then
    echo "Error: expected one frostyard-firn package version in built installer manifest: $MKOSI_MANIFEST" >&2
    exit 1
fi

declare -a PENDING_TMPFILES=()
cleanup_tmpfiles() {
    local f
    for f in "${PENDING_TMPFILES[@]+"${PENDING_TMPFILES[@]}"}"; do
        [[ -n "$f" && -e "$f" ]] && rm -f "$f"
    done
}
trap cleanup_tmpfiles EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

new_tmpfile() {
    local dst="$1"
    NEW_TMPFILE="$(mktemp --suffix=.tmp "${dst}.XXXXXX")"
    PENDING_TMPFILES+=("$NEW_TMPFILE")
}
commit_tmpfile() {
    local tmp="$1" dst="$2" i
    mv -f "$tmp" "$dst"
    for i in "${!PENDING_TMPFILES[@]}"; do
        [[ "${PENDING_TMPFILES[$i]}" == "$tmp" ]] && unset 'PENDING_TMPFILES[i]'
    done
}

mkdir -p "$DEST_DIR"

echo "Writing $DEST_DIR/$expected_name"
new_tmpfile "$DEST_DIR/$expected_name"
iso_tmp="$NEW_TMPFILE"
cp --sparse=always "$ISO_PATH" "$iso_tmp"
commit_tmpfile "$iso_tmp" "$DEST_DIR/$expected_name"

sums_file="$DEST_DIR/SHA256SUMS"
new_tmpfile "$sums_file"
sums_tmp="$NEW_TMPFILE"
(cd "$DEST_DIR" && sha256sum "$expected_name") >"$sums_tmp"
commit_tmpfile "$sums_tmp" "$sums_file"
echo "Writing $sums_file (unsigned; signing is the Phase 7 promotion step)"

# product == channel == "snosi-installer" here (unlike the OS artifact
# pipeline, where product/channel differ, e.g. "floe"/"floe-ab"): there is
# exactly one installer (firn, the successor to native-installer; core
# ADR-0027/0028), not one per product, and this value must equal the
# literal prefix of the frozen object name itself
# (snosi-installer_<version>_x86-64.iso) so promote.sh's outgoing-index
# archival step (which greps SHA256SUMS for "<channel>_<14-digit
# version>") can find this publication type's own entries.
source_commit="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse HEAD 2>/dev/null || echo unknown)"
generated_at="$(date -u +%FT%TZ)"
iso_size="$(stat -c %s "$DEST_DIR/$expected_name")"

info_file="$DEST_DIR/publication-info.json"
new_tmpfile "$info_file"
info_tmp="$NEW_TMPFILE"
cat >"$info_tmp" <<EOF
{
  "product": "snosi-installer",
  "channel": "snosi-installer",
  "version": "$VERSION",
  "dest_path": "isos/native/v1",
  "artifacts": {
    "iso": {"name": "$expected_name", "size": $iso_size}
  },
  "firn_version": "$firn_version",
  "source_commit": "$source_commit",
  "generated_at": "$generated_at"
}
EOF
commit_tmpfile "$info_tmp" "$info_file"
echo "Writing $info_file"

echo "ISO publication prepared: $DEST_DIR"
