#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fail when an automatic forky-publish.yml run has not published each forky
# product in the last 3 days (ADR-0050).
#
# Usage: GITHUB_REPOSITORY=OWNER/REPO GH_TOKEN=... check-forky-freshness.sh
#
# The evidence is the last check of the published image, a step of forky-publish,
# by the time it passed. The registry shows a tag also when its signature or
# validation failed after the push, and a job passes without this step when main
# moved on during the build. A rerun keeps the creation time of its run, for up
# to 30 days, so the creation time only ends the search.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
PRODUCTS=(floe snow snowfield sundog)
# A step name of forky-publish.yml; test/forky-publish-workflow-test.py holds
# them together.
PUBLISHED="Re-verify key signature after attestation"

since=$(date -u -d '3 days ago' +%Y-%m-%dT%H:%M:%SZ)
oldest=$(date -u -d '34 days ago' +%Y-%m-%dT%H:%M:%SZ)
declare -A fresh=()

# Newest first. No created or status filter: with one, GitHub returns at most
# 1,000 runs and says nothing about the rest.
for ((page = 1; ${#fresh[@]} < ${#PRODUCTS[@]}; page++)); do
    runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/forky-publish.yml/runs?per_page=100&page=$page" \
        --jq '.workflow_runs[] | [.id, .event, .head_branch, .created_at, .updated_at] | @tsv')
    [[ -n $runs ]] || break
    last=
    while IFS=$'\t' read -r id event branch created updated; do
        last=$created
        [[ $branch == main && $event != workflow_dispatch && ! $updated < $since ]] || continue
        jobs=$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs?filter=all&per_page=100" \
            --jq '.jobs[] | .name as $job | .steps[]? | select(.conclusion == "success") | [.completed_at, $job, .name] | @tsv')
        while IFS=$'\t' read -r completed job step; do
            for product in "${PRODUCTS[@]}"; do
                [[ $job == "forky-publish ($product, "* && $step == "$PUBLISHED" ]] || continue
                [[ ! $completed < $since ]] || continue
                [[ ${fresh[$product]:-} > $completed ]] || fresh[$product]=$completed
            done
        done <<<"$jobs"
        ((${#fresh[@]} < ${#PRODUCTS[@]})) || break
    done <<<"$runs"
    [[ ! $last < $oldest ]] || break
done

rc=0
for product in "${PRODUCTS[@]}"; do
    if [[ -n ${fresh[$product]:-} ]]; then
        echo "$product: published by an automatic run at ${fresh[$product]}"
    else
        echo "::error::no automatic run has published forky $product since $since: see the forky-publish.yml runs" >&2
        rc=1
    fi
done
exit "$rc"
