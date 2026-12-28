#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fail when :forky of a product has not moved in the last 3 days (ADR-0051).
#
# Usage: GITHUB_REPOSITORY=OWNER/REPO GH_TOKEN=... check-forky-freshness.sh
#
# The evidence is a passed step of forky-publish.yml that moves the tag,
# forward or back, by the time it finished. The registry has no such time: the
# version of the image is the time of its build, and a move back today names an
# old build. A rerun keeps the creation time of its run, for up to 30 days, so
# the creation time only ends the search. A dispatch to the image that :forky
# already has skips the step. The hold is read from the steps too: FORKY_HOLD
# belongs to the native-build environment, which this check does not enter.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
PRODUCTS=(floe snow snowfield sundog)
# The step names of forky-publish.yml; test/forky-publish-workflow-test.py
# holds them together.
FORWARD="Promote validated digest to forky"
BACK="Move the forky tag to the verified digest"
HELD="Keep the forky tag, held by FORKY_HOLD"

since=$(date -u -d '3 days ago' +%Y-%m-%dT%H:%M:%SZ)
oldest=$(date -u -d '34 days ago' +%Y-%m-%dT%H:%M:%SZ)
declare -A fresh=() held=()

# Newest first. No created or status filter: with one, GitHub returns at most
# 1,000 runs and says nothing about the rest.
for ((page = 1; ${#fresh[@]} < ${#PRODUCTS[@]}; page++)); do
    runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/forky-publish.yml/runs?per_page=100&page=$page" \
        --jq '.workflow_runs[] | [.id, .head_branch, .created_at, .updated_at] | @tsv')
    [[ -n $runs ]] || break
    last=
    while IFS=$'\t' read -r id branch created updated; do
        last=$created
        [[ $branch == main && ! $updated < $since ]] || continue
        jobs=$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs?filter=all&per_page=100" \
            --jq '.jobs[] | .name as $job | .steps[]? | select(.conclusion == "success") | [.completed_at, $job, .name] | @tsv')
        while IFS=$'\t' read -r completed job step; do
            for product in "${PRODUCTS[@]}"; do
                [[ ! $completed < $since ]] || continue
                if [[ $job == "forky-publish ($product, "* && $step == "$FORWARD" ||
                    $job == "forky-promote ($product)" && $step == "$BACK" ]]; then
                    [[ ${fresh[$product]:-} > $completed ]] || fresh[$product]=$completed
                elif [[ $job == "forky-publish ($product, "* && $step == "$HELD" ]]; then
                    [[ ${held[$product]:-} > $completed ]] || held[$product]=$completed
                fi
            done
        done <<<"$jobs"
        ((${#fresh[@]} < ${#PRODUCTS[@]})) || break
    done <<<"$runs"
    [[ ! $last < $oldest ]] || break
done

rc=0
for product in "${PRODUCTS[@]}"; do
    if [[ -n ${fresh[$product]:-} ]]; then
        echo "$product: :forky moved at ${fresh[$product]}"
    else
        reason="see the forky-publish.yml runs"
        [[ -z ${held[$product]:-} ]] || reason="held by FORKY_HOLD at ${held[$product]}"
        echo "::error::$product:forky has not moved for 3 days (since $since): $reason" >&2
        rc=1
    fi
done
exit "$rc"
