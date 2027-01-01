#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Phase 7 publication steps 8-15 (docs/native-ab-contracts.md §4/§7, plan
# "Atomic Publication Procedure"): promotes already-verified candidate
# objects (see verify-remote.sh) to their final immutable public names,
# re-downloads those final objects and checks them against the verified
# candidate digests, then signs and verifies the resulting SHA256SUMS. It
# publishes the signed index pair in the mandatory signature-first /
# manifest-last order with Cache-Control: no-store on both. Optional
# installer facts are uploaded separately after the index is live and purged.
#
# Before overwriting an existing signed index pair, the outgoing pair is
# archived under a per-version history sub-path (docs/native-ab-contracts.md's
# retention policy, plan "R2 Retention And Cost Control").
#
# Signing key (never hardcoded -- docs/native-ab-contracts.md §7 "OpenPGP
# update key": private key belongs only in the protected promotion
# environment):
#   --signing-key <file>   import this OpenPGP secret-key export (e.g.
#                           .snosi-private/os-update-signing.key for
#                           rehearsal) into an ephemeral, 0700 GNUPGHOME
#                           that is removed on exit. Mutually exclusive
#                           with --gnupghome.
#   --gnupghome <dir>      use this existing GNUPGHOME as-is (key already
#                           imported); never touched or removed. Mutually
#                           exclusive with --signing-key.
#   --key-id <id>          gpg key id/fingerprint/uid to sign with, if the
#                           homedir has more than one usable secret key.
#                           Optional; gpg's default selection is used
#                           otherwise.
#   --passphrase-file <f>  read the signing key's passphrase from this file
#                           and sign via gpg --pinentry-mode loopback. Required
#                           when the production key is passphrase-protected (it
#                           is); omit for a passphrase-less key. The file is
#                           read by gpg only, never echoed.
#   --pubring <path>      update-signing pubring for gpgv verification of
#                         the outgoing index before archival and of the
#                         new index before it goes live. Defaults to the
#                         committed shared/native-ab/keys/import-pubring.gpg.
#                         A missing or empty pubring is a hard failure.
#

# --purge-hook <cmd>: after a successful signature-first/manifest-last
# publish, <cmd> is invoked with the two final metadata URLs as arguments
# (SHA256SUMS.gpg then SHA256SUMS) -- the Cloudflare purge extension point
# (plan step 14-15: "Purge both metadata URLs during promotion"). No
# purge-hook runs anything by default; local rehearsal has nothing to purge.
#
# Usage: promote.sh [--signing-key <file> | --gnupghome <dir>]
#                    [--key-id <id>] [--purge-hook <cmd>] [--keep-candidate]
#                    <prepared-dir> <base-url> <dest>
#
#   prepared-dir  output of prepare-iso-publication.sh, also passed to
#                 publish-candidate.sh and verify-remote.sh.
#   base-url      HTTP(S) URL of the isos/native/v1 directory.
#                 Used to re-download both candidate objects (source of the
#                 copy-to-final step) and, after promotion, the FINAL
#                 objects (source of the signed SHA256SUMS).
#   dest          publication origin root, same addressing as publish-
#                 candidate.sh.
set -euo pipefail

usage() {
    cat >&2 <<'EOF'
Usage: promote.sh [--signing-key <file> | --gnupghome <dir>] [--key-id <id>]
                   [--passphrase-file <file>] [--purge-hook <cmd>]
                   [--keep-candidate] <prepared-dir> <base-url> <dest>
EOF
    exit 2
}

[[ "${1:-}" != "-h" && "${1:-}" != "--help" ]] || usage

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"
# shellcheck source=shared/native-ab/publish/publish-lib.sh
source "$SCRIPT_DIR/publish-lib.sh"

SIGNING_KEY=""
GNUPGHOME_ARG=""
KEY_ID=""
PASSPHRASE_FILE=""
PURGE_HOOK=""
KEEP_CANDIDATE=0
PUBRING="$ROOT_DIR/shared/native-ab/keys/import-pubring.gpg"
POSITIONAL=()
while [[ $# -gt 0 ]]; do
    case "$1" in
    --signing-key)
        SIGNING_KEY="$2"
        shift 2
        ;;
    --gnupghome)
        GNUPGHOME_ARG="$2"
        shift 2
        ;;
    --key-id)
        KEY_ID="$2"
        shift 2
        ;;
    --passphrase-file)
        PASSPHRASE_FILE="$2"
        shift 2
        ;;
    --pubring)
        PUBRING="$2"
        shift 2
        ;;
    --purge-hook)
        PURGE_HOOK="$2"
        shift 2
        ;;
    --keep-candidate)
        KEEP_CANDIDATE=1
        shift
        ;;
    -h | --help)
        usage
        ;;
    --)
        shift
        break
        ;;
    -*)
        echo "Error: unknown option: $1" >&2
        usage
        ;;
    *)
        POSITIONAL+=("$1")
        shift
        ;;
    esac
done
POSITIONAL+=("$@")
[[ ${#POSITIONAL[@]} -eq 3 ]] || usage
PREPARED_DIR="${POSITIONAL[0]}"
BASE_URL="${POSITIONAL[1]%/}"
DEST="${POSITIONAL[2]}"

if [[ -n "$SIGNING_KEY" && -n "$GNUPGHOME_ARG" ]]; then
    echo "Error: --signing-key and --gnupghome are mutually exclusive" >&2
    exit 1
fi
if [[ -z "$SIGNING_KEY" && -z "$GNUPGHOME_ARG" ]]; then
    echo "Error: one of --signing-key or --gnupghome is required" >&2
    exit 1
fi

for command in jq curl sha256sum gpg gpgv; do
    command -v "$command" >/dev/null || { echo "Error: required command not found: $command" >&2; exit 1; }
done
# Both index checks need a usable pubring.
[[ -s "$PUBRING" ]] || { echo "Error: pubring not found or empty: $PUBRING" >&2; exit 1; }
[[ -d "$PREPARED_DIR" ]] || { echo "Error: prepared-dir not found: $PREPARED_DIR" >&2; exit 1; }
PREPARED_DIR="$(cd "$PREPARED_DIR" && pwd)"

read_publication_info "$PREPARED_DIR"
echo "Product: $PUB_PRODUCT  Channel: $PUB_CHANNEL  Version: $PUB_VERSION"

# ---------------------------------------------------------------------------
# Signing key setup
# ---------------------------------------------------------------------------

if [[ -n "$SIGNING_KEY" ]]; then
    [[ -f "$SIGNING_KEY" ]] || { echo "Error: signing key file not found: $SIGNING_KEY" >&2; exit 1; }
    GNUPGHOME="$(mktemp -d /var/tmp/promote-gnupghome.XXXXXX)"
    chmod 700 "$GNUPGHOME"
    register_cleanup "rm -rf '$GNUPGHOME'"
    # Never echo key material; gpg --import's own stderr summary (key id,
    # uid) is the only output this produces.
    GNUPGHOME="$GNUPGHOME" gpg --batch --quiet --import "$SIGNING_KEY"
else
    [[ -d "$GNUPGHOME_ARG" ]] || { echo "Error: --gnupghome directory not found: $GNUPGHOME_ARG" >&2; exit 1; }
    GNUPGHOME="$GNUPGHOME_ARG"
fi
export GNUPGHOME

declare -a GPG_SIGN_ARGS=(--batch --yes --detach-sign)
[[ -z "$KEY_ID" ]] || GPG_SIGN_ARGS+=(--local-user "$KEY_ID")
# A passphrase-protected signing key (the production key is) cannot sign under
# plain --batch. Supply the passphrase via loopback so gpg reads it from the
# file non-interactively; the file is never echoed and is the caller's to
# manage (the CI workflow writes it runner-local and removes it in cleanup).
if [[ -n "$PASSPHRASE_FILE" ]]; then
    [[ -f "$PASSPHRASE_FILE" ]] || { echo "Error: passphrase file not found: $PASSPHRASE_FILE" >&2; exit 1; }
    GPG_SIGN_ARGS+=(--pinentry-mode loopback --passphrase-file "$PASSPHRASE_FILE")
fi

# ---------------------------------------------------------------------------
# Step 8: copy verified candidate objects to their final immutable names.
# ---------------------------------------------------------------------------

dest_parse "$DEST"
product_dir="$PUB_DEST_PATH"
candidate_rel="$(candidate_subpath "$PUB_VERSION")"

WORK_DIR="$(mktemp -d /var/tmp/promote.XXXXXX)"
register_cleanup "rm -rf '$WORK_DIR'"

echo "Promoting candidate objects to final names ($product_dir/):"
mapfile -t object_names < <(candidate_object_names "$PREPARED_DIR")
[[ ${#object_names[@]} -gt 0 ]] || { echo "Error: SHA256SUMS in $PREPARED_DIR lists no objects" >&2; exit 1; }

# Use the R2 server-side copy. Streaming the ISO to attach custom metadata
# failed on production R2 (run 52867764678); installer info is optional.
for name in "${object_names[@]}"; do
    [[ -n "$name" ]] || continue
    echo "  $name"
    dest_copy_object "$product_dir/$candidate_rel/$name" "$product_dir/$name" \
        "public, max-age=31536000, immutable"
done

# ---------------------------------------------------------------------------
# Step 9: generate SHA256SUMS over the exact bytes served at the final
# names. Require the re-downloaded bytes to match the digests used to
# verify the candidates; otherwise stop before signing or touching the
# live index, even if the copy and HTTP GET both reported success.
# ---------------------------------------------------------------------------

final_url="$BASE_URL"
sums_new="$WORK_DIR/SHA256SUMS"
: >"$sums_new"
echo "Re-downloading final objects to generate the signed index:"
for name in "${object_names[@]}"; do
    [[ -n "$name" ]] || continue
    obj_url="$final_url/$name"
    obj_tmp="$WORK_DIR/obj-$name"
    http_get_to_file "$obj_url" "$obj_tmp" || {
        echo "Error: could not re-download promoted object from $obj_url" >&2
        exit 1
    }
    hash="$(sha256sum "$obj_tmp" | cut -d' ' -f1)"
    rm -f "$obj_tmp"
    expected_hash="$(candidate_object_sha256 "$PREPARED_DIR" "$name")"
    if [[ "$hash" != "$expected_hash" ]]; then
        echo "Error: final object digest mismatch for $name; live index unchanged" >&2
        exit 1
    fi
    printf '%s  %s\n' "$hash" "$name" >>"$sums_new"
    echo "  $name  $hash"
done

# ---------------------------------------------------------------------------
# Archive the OUTGOING signed index pair (if any) before it is overwritten.
# The history path uses the version parsed from the outgoing index's object
# names, not an arbitrary counter.
#
# Only archives a pair that gpgv itself accepts against $PUBRING. An outgoing
# index that does NOT verify (e.g. a previous promotion was interrupted, or
# something upstream left signature and manifest disagreeing) must never
# silently clobber a GOOD pair already sitting in .history/<version>/ from an
# earlier, valid promotion. Skips archiving (with a warning) rather than
# aborting the promotion:
# the NEW version being promoted right now is not at fault for an already-
# broken outgoing index, and refusing to publish it over that would only
# compound the incident.
# ---------------------------------------------------------------------------

if dest_object_exists "$product_dir/SHA256SUMS" && dest_object_exists "$product_dir/SHA256SUMS.gpg"; then
    old_sums="$WORK_DIR/old-SHA256SUMS"
    old_sig="$WORK_DIR/old-SHA256SUMS.gpg"
    if dest_read_object "$product_dir/SHA256SUMS" "$old_sums" && dest_read_object "$product_dir/SHA256SUMS.gpg" "$old_sig"; then
        # Matches ANY object name starting with "<channel>_<14-digit
        # version>" -- not only "*.manifest.json" -- so this also works for
        # publication types with no manifest object at all (e.g. the
        # installer ISO, whose SHA256SUMS only ever lists a single
        # "<channel>_<version>_x86-64.iso" entry, docs/native-ab-
        # contracts.md "Installer ISO"). The trailing "|| true" is required:
        # under `set -o pipefail`, grep finding zero matches (a channel
        # whose outgoing index this script cannot parse at all) exits 1, and
        # that would otherwise silently kill this script via `set -e` on the
        # plain assignment below -- caught via test/native-publication-
        # pipeline-test.sh's ISO-shaped fixture leg, which is the first
        # publication type without a "*.manifest.json" entry to promote
        # twice in a row.
        old_version="$( { grep -oE "${PUB_CHANNEL}_[0-9]{14}" "$old_sums" || true; } |
            grep -oE '[0-9]{14}' | sort -n | tail -1 || true)"
        if [[ -z "$old_version" || "$old_version" == "$PUB_VERSION" ]]; then
            echo "Outgoing index already advertises $PUB_VERSION (or is unparseable); nothing to archive."
        elif ! gpgv --keyring "$PUBRING" "$old_sig" "$old_sums" 2>/dev/null; then
            echo "WARNING: outgoing index (claims version $old_version) does not verify against $PUBRING -- skipping archival rather than overwriting a possibly-good .history/$old_version/ entry with a broken one. The NEW promotion below is unaffected." >&2
        else
            echo "Archiving outgoing signed index (version $old_version) to $(history_subpath "$old_version")/"
            history_rel="$product_dir/$(history_subpath "$old_version")"
            dest_copy_object "$product_dir/SHA256SUMS" "$history_rel/SHA256SUMS"
            dest_copy_object "$product_dir/SHA256SUMS.gpg" "$history_rel/SHA256SUMS.gpg"
        fi
    fi
else
    echo "No existing signed index to archive (first promotion for $PUB_PRODUCT)."
fi

# ---------------------------------------------------------------------------
# Step 10-13: sign and verify, then upload signature FIRST, manifest LAST, both
# Cache-Control: no-store. This ordering is what makes the short disagreement
# window fail closed (plan: "an old manifest and new detached signature
# disagree" -- never the reverse, an old signature covering a manifest that
# has already changed).
# ---------------------------------------------------------------------------

sig_new="$WORK_DIR/SHA256SUMS.gpg"
gpg "${GPG_SIGN_ARGS[@]}" -o "$sig_new" "$sums_new"
if ! gpgv --keyring "$PUBRING" "$sig_new" "$sums_new"; then
    echo "Error: new index signature verification failed; live index unchanged" >&2
    exit 1
fi

echo "Uploading SHA256SUMS.gpg (signature) FIRST..."
dest_put_file "$sig_new" "$product_dir/SHA256SUMS.gpg" "no-store"
echo "Uploading SHA256SUMS (manifest) LAST..."
dest_put_file "$sums_new" "$product_dir/SHA256SUMS" "no-store"

# ---------------------------------------------------------------------------
# Step 14-15: Cloudflare purge extension point. Documented no-op locally --
# there is nothing to purge against a plain directory/http.server origin.
# ---------------------------------------------------------------------------

sig_url="$BASE_URL/SHA256SUMS.gpg"
sums_url="$BASE_URL/SHA256SUMS"
if [[ -n "$PURGE_HOOK" ]]; then
    echo "Running purge hook: $PURGE_HOOK $sig_url $sums_url"
    eval "$PURGE_HOOK" "$sig_url" "$sums_url"
else
    echo "No --purge-hook given; nothing purged (expected for local rehearsal -- see docs/native-ab-publication.md for the real Cloudflare purge command)."
fi

# Start optional work after the index writes and any CDN purge. Bound each
# optional R2 operation. Skip rclone 1.60.1's versioned post-PUT HEAD on the
# two facts uploads: R2 can return 501 after accepting the PUT.
# Demand a byte-for-byte candidate readback before touching the live key.
optional_rclone_timeout=20s
info_ready=0
info_name="installer-info-data.json"
info_candidate="$product_dir/$candidate_rel/$info_name"
info_new="$WORK_DIR/$info_name"
info_readback="$WORK_DIR/readback-$info_name"
if (( ${#object_names[@]} != 1 )) || ! jq -es --arg name "${object_names[0]}" '
    select(length == 1) | .[0]
    | select(.version | strings | test("\\A[0-9]{14}\\z"))
    | select($name == "snosi-installer_\(.version)_x86-64.iso")
    | select(.firn_version | strings | test("\\A[0-9][0-9A-Za-z.+:~\\-]*\\z"))
    | select(.source_commit | strings | test("\\A[0-9a-f]{40}\\z"))
    | {iso_version: .version, iso_name: $name, firn_version, snosi_commit: .source_commit}
' "$PREPARED_DIR/publication-info.json" >"$info_new"; then
    echo "::warning::Installer facts are missing or invalid; leaving $info_name unchanged." >&2
elif ! dest_put_file "$info_new" "$info_candidate" "no-store" "$optional_rclone_timeout" --s3-no-head; then
    echo "::warning::Installer facts candidate upload failed; leaving $info_name unchanged." >&2
elif ! dest_read_object "$info_candidate" "$info_readback" "$optional_rclone_timeout" || ! cmp -s "$info_new" "$info_readback"; then
    echo "::warning::Installer facts candidate readback failed; leaving $info_name unchanged." >&2
else
    info_ready=1
fi

# ---------------------------------------------------------------------------
# Candidate cleanup (best-effort tidiness; not required for correctness --
# the final ISO and the checked local facts are independent copies).
# Do it before the live facts write so that write is the last R2 operation.
# ---------------------------------------------------------------------------

if [[ "$KEEP_CANDIDATE" == 0 ]]; then
    case "$DEST_KIND" in
    local)
        rm -rf "${DEST_LOCAL_ROOT:?}/$product_dir/$candidate_rel"
        ;;
    rclone)
        _publish_rclone "$optional_rclone_timeout" purge "$DEST_RCLONE_TARGET/$product_dir/$candidate_rel" 2>/dev/null || true
        ;;
    esac
fi

if (( info_ready )); then
    if dest_put_file "$info_readback" "$product_dir/$info_name" "no-store" "$optional_rclone_timeout" --s3-no-head; then
        echo "Published $info_name for $PUB_VERSION."
    else
        echo "::warning::Live installer facts upload failed; ISO promotion is unaffected." >&2
    fi
fi

echo "Promoted $PUB_CHANNEL $PUB_VERSION: $sig_url then $sums_url"
