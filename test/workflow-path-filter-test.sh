#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Keep documentation and standalone worker changes out of expensive image CI.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKFLOWS="$ROOT_DIR/.github/workflows"

PASS=0
FAIL=0
pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

trigger_block() { # workflow event
    local workflow=$1 event=$2
    awk -v header="  $event:" '
        $0 == header { in_event=1 }
        in_event && $0 ~ /^  [[:alnum:]_-]+:$/ && $0 != header { exit }
        in_event { print }
    ' "$workflow"
}

path_filter_block() { # workflow event filter
    local workflow=$1 event=$2 filter=$3
    trigger_block "$workflow" "$event" | awk -v header="    $filter:" '
        $0 == header { in_filter=1; next }
        in_filter && $0 ~ /^    [[:alnum:]_-]+:$/ { exit }
        in_filter { print }
    '
}

assert_ignored() { # description workflow event path
    local description=$1 workflow=$2 event=$3 path=$4 block
    block=$(trigger_block "$workflow" "$event")
    if [[ $block == *"- \"$path\""* ]]; then
        pass "$description"
    else
        fail "$description"
    fi
}

assert_not_ignored() { # description workflow event path
    local description=$1 workflow=$2 event=$3 path=$4 block
    block=$(trigger_block "$workflow" "$event")
    if [[ $block == *"- \"$path\""* ]]; then
        fail "$description"
    else
        pass "$description"
    fi
}

assert_included() { # description workflow event path
    local description=$1 workflow=$2 event=$3 path=$4 block
    block=$(path_filter_block "$workflow" "$event" paths)
    if [[ $block == *"- \"$path\""* ]]; then
        pass "$description"
    else
        fail "$description"
    fi
}

assert_positive_path_filter() { # description workflow event
    local description=$1 workflow=$2 event=$3 block
    block=$(trigger_block "$workflow" "$event")
    if [[ $block == *"    paths:"* && $block != *"    paths-ignore:"* ]]; then
        pass "$description"
    else
        fail "$description"
    fi
}

common_ignored_paths=(
    '**/*.md'
    '.agents/**'
    '.claude/**'
    '.knowledge/**'
    '.memory/**'
    'docs/**'
    'skills/**'
    'workers/**'
    '.github/workflows/build-installer-iso.yml'
    '.github/workflows/deploy-native-installer-redirect.yml'
)

# Workflows that never run on push/PR (scheduled, dispatch-only, or
# issue/review-event) plus repository metadata: changing them cannot affect
# any push/PR-triggered build or contract job, so none of the expensive
# workflows may re-run for them (Dependabot bumps these files).
inert_ci_paths=(
    '.github/workflows/ai-fix-requested.yml'
    '.github/workflows/bootc-secure-nightly.yml'
    '.github/workflows/check-dependencies.yml'
    '.github/workflows/check-packages.yml'
    '.github/workflows/claude.yml'
    '.github/workflows/forky-publish.yml'
    '.github/workflows/nightly-compliance.yml'
    '.github/workflows/pr-triage-dispatch.yml'
    '.github/workflows/scorecard.yml'
    '.github/workflows/test-install.yml'
    '.github/workflows/triage.yml'
    '.github/ISSUE_TEMPLATE/**'
    '.github/prompts/**'
    '.github/actionlint.yaml'
    '.github/auto-qa-tuning.json'
    '.github/dependabot.yml'
    '.github/renovate.json5'
)

for event in push pull_request; do
    for path in "${common_ignored_paths[@]}"; do
        assert_ignored "build-images.yml $event ignores $path" \
            "$WORKFLOWS/build-images.yml" "$event" "$path"
    done
done

for name in build-images.yml test-bootc-secure.yml; do
    workflow="$WORKFLOWS/$name"
    for event in push pull_request; do
        for path in "${inert_ci_paths[@]}"; do
            assert_ignored "$name $event ignores inert $path" "$workflow" "$event" "$path"
        done
    done
done

# build.yml names its inputs instead (ADR-0066). sysext-build-inputs-test.py
# holds that list to the files that a sysext build reads, so the paths above
# start no sysext build.
for event in push pull_request; do
    assert_positive_path_filter "build.yml $event uses only a positive path filter" \
        "$WORKFLOWS/build.yml" "$event"
    for path in "${common_ignored_paths[@]}" "${inert_ci_paths[@]}"; do
        assert_not_ignored "build.yml $event does not list $path" \
            "$WORKFLOWS/build.yml" "$event" "$path"
    done
    # check-packages.yml changes this file to start a build with a new package.
    assert_included "build.yml $event starts on the APT package sentinel" \
        "$WORKFLOWS/build.yml" "$event" 'shared/download/package-versions.json'
done

# forky-mechanics.yml runs on pull_request only (plus dispatch and schedule).
for path in "${inert_ci_paths[@]}"; do
    assert_ignored "forky-mechanics.yml pull_request ignores inert $path" \
        "$WORKFLOWS/forky-mechanics.yml" pull_request "$path"
done

# A new workflow that never runs on push or a pull request (scheduled,
# dispatch-only or issue-event) must join inert_ci_paths, so that the lists
# above stay complete: an edit of it alone starts no image build.
workflow_events() { # workflow: print the event names under the top-level on:
    awk '/^on:/ { in_on=1; next }
        in_on && /^[^ #]/ { exit }
        in_on && /^  [a-z_]+:/ { sub(/:.*/, ""); gsub(/ /, ""); print }' "$1"
}
for workflow in "$WORKFLOWS"/*.yml; do
    path=.github/workflows/$(basename "$workflow")
    mapfile -t events < <(workflow_events "$workflow")
    if ((${#events[@]} == 0)); then
        fail "$path names its trigger events"
        continue
    fi
    runs_on_change=0
    for event in "${events[@]}"; do
        case $event in
            push | pull_request | pull_request_target | merge_group) runs_on_change=1 ;;
        esac
    done
    ((runs_on_change)) && continue
    listed=0
    for inert in "${inert_ci_paths[@]}"; do
        [[ $inert == "$path" ]] && listed=1
    done
    if ((listed)); then
        pass "inert workflow $path is in inert_ci_paths"
    else
        fail "inert workflow $path is in inert_ci_paths"
    fi
done

# The risk-paths list and its caller run only through pull_request_target,
# so an edit of either must start no image or sysext build.
risk_path_files=(
    '.github/risk-paths.json'
    '.github/workflows/risk-paths.yml'
)
for event in push pull_request; do
    for path in "${risk_path_files[@]}"; do
        assert_ignored "build-images.yml $event ignores risk-path file $path" \
            "$WORKFLOWS/build-images.yml" "$event" "$path"
        assert_not_ignored "build.yml $event does not list risk-path file $path" \
            "$WORKFLOWS/build.yml" "$event" "$path"
    done
done


installer_iso_inputs=(
    '.github/workflows/build-installer-iso.yml'
    '.github/workflows/build.yml'
    'cosign.pub'
    'mkosi.conf'
    'mkosi.version'
    'mkosi.profiles/firn-installer/**'
    'mkosi.sandbox/**'
    'mkosi.tools.sandbox/**'
    'shared/download/image-checksums.json'
    'shared/download/sysext-checksums.json'
    'shared/download/verified-download.sh'
    'shared/firn-installer/**'
    'shared/native-ab/ci/**'
    'shared/native-ab/keys/import-pubring.gpg'
    'shared/native-ab/keys/mok-2026.crt'
    'shared/native-ab/publish/**'
    'shared/bootc-secure/package-manager/**'
    'test/lib/vm.sh'
    'test/native-iso-boot-smoke-test.sh'
)
assert_positive_path_filter 'build-installer-iso.yml push uses only a positive path filter' \
    "$WORKFLOWS/build-installer-iso.yml" push
for path in "${installer_iso_inputs[@]}"; do
    assert_included "build-installer-iso.yml push includes $path" \
        "$WORKFLOWS/build-installer-iso.yml" push "$path"
done

# A stale ISO input silently suppresses rebuilds; a stale run-step path fails
# only after the publication workflow starts. Check both against the checkout.
if python3 - "$ROOT_DIR" "$WORKFLOWS/build-installer-iso.yml" <<'PY'
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
workflow = Path(sys.argv[2]).read_text()
paths = re.findall(r'\./(?:shared|test)/[A-Za-z0-9_./-]+', workflow)
paths += re.findall(r'^\s+- "((?:shared|test)/[^"]+)"$', workflow, re.M)
missing = []
for path in paths:
    path = path.removeprefix('./')
    # A trailing /** denotes a directory, not a concrete file.
    fixed = path[:-3] if path.endswith('/**') else path
    if not (root / fixed).exists():
        missing.append(path)
if missing:
    print('missing installer workflow inputs: ' + ', '.join(sorted(set(missing))), file=sys.stderr)
    sys.exit(1)
PY
then
    pass 'installer ISO workflow script references and input paths exist'
else
    fail 'installer ISO workflow script references and input paths exist'
fi

# Load-bearing triggers that must never be ignored:
# - build.yml carries the canonical mkosi pin read by
#   shared/native-ab/ci/bootstrap-mkosi.sh (used by the installer ISO build).
# - check-bootc-publication-guard.sh validates build-images.yml on every
#   test-bootc-secure contracts run.
for event in push pull_request; do
    assert_not_ignored "bootc contracts $event still trigger on build-images.yml (publication guard input)" \
        "$WORKFLOWS/test-bootc-secure.yml" "$event" '.github/workflows/build-images.yml'
    assert_not_ignored "bootc contracts $event still trigger on docs/** (bootc-secure docs contracts)" \
        "$WORKFLOWS/test-bootc-secure.yml" "$event" 'docs/**'
    assert_not_ignored "bootc contracts $event still trigger on Markdown (docs/bootc-secure-*.md)" \
        "$WORKFLOWS/test-bootc-secure.yml" "$event" '**/*.md'
done

# The Forky systemd sentinel (shared/download/forky-versions.json) records an
# acknowledged family version that no build reads. Its PR must still build the
# secure bootc profiles on the new family. Sysexts never install from Forky.
forky_sentinel='shared/download/forky-versions.json'
for event in push pull_request; do
    assert_not_ignored "build-images.yml $event still triggers on the Forky systemd sentinel" \
        "$WORKFLOWS/build-images.yml" "$event" "$forky_sentinel"
    assert_not_ignored "build.yml $event does not list the Forky systemd sentinel" \
        "$WORKFLOWS/build.yml" "$event" "$forky_sentinel"
done

# The forky mechanics build (ADR-0037) reads every image input that a trixie
# Floe build reads. Its pull_request trigger must ignore nothing that
# build-images.yml treats as an input: a positive path list misses fragments
# (the bootc pin of #1300 was one), and a missed input lets a PR break forky
# with no forky build.
forky=$WORKFLOWS/forky-mechanics.yml
forky_block=$(trigger_block "$forky" pull_request)
if [[ $forky_block == *"    paths-ignore:"* && $forky_block != *"    paths:"* ]]; then
    pass 'forky-mechanics.yml pull_request uses paths-ignore, not a positive path list'
else
    fail 'forky-mechanics.yml pull_request uses paths-ignore, not a positive path list'
fi
mapfile -t forky_ignored < <(path_filter_block "$forky" pull_request paths-ignore |
    sed -nE 's/^ +- "(.*)"$/\1/p')
image_ignored=$(path_filter_block "$WORKFLOWS/build-images.yml" pull_request paths-ignore)
if ((${#forky_ignored[@]} == 0)); then
    fail 'forky-mechanics.yml pull_request paths-ignore lists entries'
fi
for path in "${forky_ignored[@]}"; do
    if [[ $image_ignored == *"- \"$path\""* ]]; then
        pass "forky-mechanics.yml ignores $path only because build-images.yml does"
    else
        fail "forky-mechanics.yml ignores $path, an input that build-images.yml builds on"
    fi
done
forky_inputs=(
    'shared/packages/bootc/mkosi.conf'
    'shared/packages/bootc/forky.conf'
    'shared/bootc-secure/forky.conf'
    'shared/bootc-secure/suite/forky/tree/usr/lib/snosi/bootc-secure.json'
    'shared/packages/floe/mkosi.conf'
    'mkosi.profiles/floe/mkosi.conf'
    'shared/bootc-secure/mkosi.conf'
    'shared/outformat/image/mkosi.conf'
    'shared/suite/forky/known-gaps.tsv'
    '.github/workflows/forky-mechanics.yml'
)
for path in "${forky_inputs[@]}"; do
    if [[ ! -e $ROOT_DIR/$path ]]; then
        fail "forky input $path exists"
        continue
    fi
    if python3 - "$path" "${forky_ignored[@]}" <<'PY'
import fnmatch
import sys

path, patterns = sys.argv[1], sys.argv[2:]
# GitHub globs: ** crosses /, * does not; fnmatch's * crosses / too, so it
# can only over-match here, which makes this check stricter.
sys.exit(1 if any(fnmatch.fnmatch(path, p.replace('**', '*')) for p in patterns) else 0)
PY
    then
        pass "forky-mechanics.yml pull_request builds on $path"
    else
        fail "forky-mechanics.yml pull_request ignores $path"
    fi
done

if [[ -f "$WORKFLOWS/claude.yml" || -f "$WORKFLOWS/claude-code-review.yml" ]]; then
    pass 'ACMM GitHub Actions AI integration workflow exists'
else
    fail 'ACMM GitHub Actions AI integration workflow exists'
fi

bootc_contract_ignored_paths=(
    'workers/**'
    '.github/workflows/deploy-native-installer-redirect.yml'
    '.agents/**'
    '.claude/**'
    '.knowledge/**'
    '.memory/**'
    'skills/**'
    '.github/workflows/build-installer-iso.yml'
    'README.md'
    'AGENTS.md'
    'shared/download/package-versions.json'
    'latest-versions.txt'
    'shared/download/sysext-checksums.json'
    'shared/download/image-checksums.json'
    'shared/download/forky-versions.json'
)
for event in push pull_request; do
    for path in "${bootc_contract_ignored_paths[@]}"; do
        assert_ignored "bootc contracts $event ignores $path" \
            "$WORKFLOWS/test-bootc-secure.yml" "$event" "$path"
    done
done

if grep -Eq '^  push:' "$WORKFLOWS/scorecard.yml"; then
    fail 'Scorecard does not run after every push'
else
    pass 'Scorecard does not run after every push'
fi
if grep -Eq '^  schedule:' "$WORKFLOWS/scorecard.yml"; then
    pass 'Scorecard retains its weekly schedule'
else
    fail 'Scorecard retains its weekly schedule'
fi

printf '# Results: %d passed, %d failed, %d total\n' "$PASS" "$FAIL" "$((PASS + FAIL))"
[[ $FAIL -eq 0 ]]
