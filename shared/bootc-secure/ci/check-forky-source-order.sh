#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Say if the image that this forky-publish.yml run built may take over the
# :forky tag of its product (ADR-0051).
#
# Usage: check-forky-source-order.sh IMAGE AUTH_FILE
#   with GH_TOKEN and the GITHUB_REPOSITORY, GITHUB_RUN_ID and GITHUB_SHA of
#   the run
#
# Prints 1 word:
#   yes         :forky does not exist, or its commit is this one or an
#               ancestor of it
#   older       :forky already has a newer commit
#   moved-back  a promote=true dispatch moved :forky after this run was
#               created; the run may have read FORKY_HOLD before it was set
# It fails when it cannot tell, so :forky then stays where it is. It reads
# only. The caller holds the concurrency group of the product, so :forky does
# not move between this answer and the move.
set -euo pipefail

if [[ $# -ne 2 ]]; then
    printf 'usage: %s IMAGE AUTH_FILE\n' "${0##*/}" >&2
    exit 2
fi
IMAGE=$1
AUTH_FILE=$2
: "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_ID:?}"
[[ ${GITHUB_SHA:?} =~ ^[0-9a-f]{40}$ ]] || { printf 'invalid commit: %s\n' "$GITHUB_SHA" >&2; exit 2; }
API="repos/$GITHUB_REPOSITORY"

# A rerun has a new start time and has read the variables again.
started=$(gh api "$API/actions/runs/$GITHUB_RUN_ID" --jq .run_started_at)
[[ $started =~ ^[0-9]{4}-[0-9-]+T[0-9:]+Z$ ]] || {
    printf 'cannot read the start of run %s: %s\n' "$GITHUB_RUN_ID" "$started" >&2
    exit 1
}
dispatches=$(gh api "$API/actions/workflows/forky-publish.yml/runs?branch=main&event=workflow_dispatch&per_page=100" \
    --jq '.workflow_runs[] | [.id, .updated_at] | @tsv')
while IFS=$'\t' read -r id updated; do
    [[ -n $id && ! $updated < $started ]] || continue
    moves=$(gh api "$API/actions/runs/$id/jobs?filter=all&per_page=100" \
        --jq '.jobs[] | select(.conclusion == "success") | [.completed_at, .name] | @tsv')
    while IFS=$'\t' read -r completed job; do
        if [[ $job == "forky-promote (${IMAGE##*/})" && ! $completed < $started ]]; then
            echo moved-back
            exit 0
        fi
    done <<<"$moves"
done <<<"$dispatches"

# A missing :forky tag is no obstacle; any other read error fails.
err=$(mktemp)
trap 'rm -f "$err"' EXIT
if ! url=$(skopeo inspect --no-tags --authfile "$AUTH_FILE" \
    --format '{{ index .Labels "org.opencontainers.image.url" }}' "docker://$IMAGE:forky" 2>"$err"); then
    if grep -qi 'manifest unknown' "$err"; then
        echo yes
        exit 0
    fi
    cat "$err" >&2
    exit 1
fi
current=${url##*/tree/}
[[ $current =~ ^[0-9a-f]{40}$ ]] || {
    printf 'cannot read the commit of %s:forky from its url label: %s\n' "$IMAGE" "$url" >&2
    exit 1
}
order=$(gh api "$API/compare/$current...$GITHUB_SHA" --jq .status)
case "$order" in
    ahead | identical) echo yes ;;
    behind) echo older ;;
    *)
        printf 'cannot order %s (:forky) and %s (this run): %s\n' "$current" "$GITHUB_SHA" "$order" >&2
        exit 1
        ;;
esac
