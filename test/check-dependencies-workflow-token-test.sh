#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKFLOW="$ROOT_DIR/.github/workflows/check-dependencies.yml"

PASS=0
FAIL=0
pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

extract_run_step() {
    local name=$1 output=$2
    awk -v header="      - name: $name" '
        $0 == header {
            in_step = 1
            next
        }
        in_step && $0 == "        run: |" {
            found = 1
            in_run = 1
            next
        }
        in_run && $0 == "" {
            print
            next
        }
        in_run && substr($0, 1, 10) == "          " {
            print substr($0, 11)
            next
        }
        in_run {
            exit
        }
        END {
            if (!found) {
                exit 1
            }
        }
    ' "$WORKFLOW" >"$output"
}

extract_run_step 'Check for image dependency updates' "$work/check.sh"
extract_run_step 'Check workflow update authorization' "$work/auth.sh"
extract_run_step 'Update image dependencies' "$work/update.sh"

GITHUB_OUTPUT="$work/auth-output"
WORKFLOW_PAT='' GITHUB_OUTPUT="$GITHUB_OUTPUT" bash "$work/auth.sh" >"$work/auth-log"
if grep -Fq 'can_update=false' "$GITHUB_OUTPUT" &&
    grep -Fq '::warning::WORKFLOW_PAT is not configured' "$work/auth-log"; then
    pass 'missing WORKFLOW_PAT disables workflow-file updates with a warning'
else
    fail 'missing WORKFLOW_PAT disables workflow-file updates with a warning'
fi

GITHUB_OUTPUT="$work/auth-output-present"
WORKFLOW_PAT=present GITHUB_OUTPUT="$GITHUB_OUTPUT" bash "$work/auth.sh"
if grep -Fq 'can_update=true' "$GITHUB_OUTPUT"; then
    pass 'configured WORKFLOW_PAT enables workflow-file updates'
else
    fail 'configured WORKFLOW_PAT enables workflow-file updates'
fi

make_fixture() {
    local fixture=$1
    mkdir -p \
        "$fixture/.github/workflows" \
        "$fixture/shared/download" \
        "$fixture/shared/outformat/image"
    cat >"$fixture/.github/workflows/build-images.yml" <<'EOF'
env:
  syft-version: v1.0.0
EOF
    cp "$fixture/.github/workflows/build-images.yml" "$fixture/.github/workflows/forky-publish.yml"
    local pin='            cosign-release: "v3.1.7"'
    printf '%s\n' "$pin" >>"$fixture/.github/workflows/build-images.yml"
    printf '%s\n' "$pin" "$pin" >>"$fixture/.github/workflows/forky-publish.yml"
    printf '%s\n' "$pin" >"$fixture/.github/workflows/test-install.yml"
    printf '{"cosign-installer":{"version":"3.1.7","url":"old","sha256":"old"}}\n' \
        >"$fixture/shared/download/image-checksums.json"
    printf 'CHUNKAH_IMAGE="quay.io/coreos/chunkah@sha256:%064d"\n' 0 \
        >"$fixture/shared/outformat/image/chunkah-package.sh"
    git -C "$fixture" init -q
    git -C "$fixture" config user.email fixture@example.invalid
    git -C "$fixture" config user.name fixture
    git -C "$fixture" add .
    git -C "$fixture" commit -qm fixture
}

run_update() {
    local fixture=$1 workflow_updates_enabled=$2 chunkah_update=$3 syft_update=${4:-true}
    local cosign_update=${5:-false}
    local digest
    digest="sha256:$(printf '%064d' 1)"
    (
        cd "$fixture"
        PATH="$work/bin:$PATH" GITHUB_OUTPUT="$fixture/output" \
            COSIGN_UPDATE="$cosign_update" COSIGN_VERSION=v3.1.8 \
            SYFT_UPDATE="$syft_update" \
            SYFT_VERSION=v1.1.0 \
            CHUNKAH_UPDATE="$chunkah_update" \
            CHUNKAH_DIGEST="$digest" \
            WORKFLOW_UPDATES_ENABLED="$workflow_updates_enabled" \
            bash -e "$work/update.sh"
    )
}

fixture="$work/workflow-only-missing-token"
make_fixture "$fixture"
run_update "$fixture" false false
if git -C "$fixture" diff --quiet &&
    grep -Fq 'has_changes=false' "$fixture/output"; then
    pass 'workflow-only updates produce no change without WORKFLOW_PAT'
else
    fail 'workflow-only updates produce no change without WORKFLOW_PAT'
fi

fixture="$work/workflow-token-present"
make_fixture "$fixture"
run_update "$fixture" true false
for workflow in build-images forky-publish; do
    if [[ $(grep -Fc "syft-version: v1.1.0" "$fixture/.github/workflows/$workflow.yml") == 1 ]] &&
        grep -Fq 'has_changes=true' "$fixture/output"; then
        pass "syft updates the expected pin in $workflow with WORKFLOW_PAT"
    else
        fail "syft updates the expected pin in $workflow with WORKFLOW_PAT"
    fi
done

# Exercise 0 and 2 matches in each target.
# A failed preflight must leave both workflows byte-identical to their inputs.
pin='syft-version: v1.0.0'
for workflow in build-images forky-publish; do
    for count in 0 2; do
        fixture="$work/bad-count-$workflow-$count"
        make_fixture "$fixture"
        target="$fixture/.github/workflows/$workflow.yml"
        if [[ "$count" == 0 ]]; then
            grep -Fv "$pin" "$target" >"$fixture/changed"
            mv "$fixture/changed" "$target"
        else
            printf '  %s\n' "$pin" >>"$target"
        fi
        cp "$fixture/.github/workflows/build-images.yml" "$fixture/build-images.before"
        cp "$fixture/.github/workflows/forky-publish.yml" "$fixture/forky-publish.before"
        if run_update "$fixture" true false >"$fixture/log" 2>&1; then
            fail "syft rejects $count matches in $workflow"
        elif grep -Fq "in .github/workflows/$workflow.yml, found $count" "$fixture/log" &&
            cmp -s "$fixture/build-images.before" "$fixture/.github/workflows/build-images.yml" &&
            cmp -s "$fixture/forky-publish.before" "$fixture/.github/workflows/forky-publish.yml"; then
            pass "syft rejects $count matches in $workflow before editing either workflow"
        else
            fail "syft rejects $count matches in $workflow before editing either workflow"
        fi
    done
done

fixture="$work/mixed-missing-token"
make_fixture "$fixture"
run_update "$fixture" false true
if git -C "$fixture" diff --quiet -- .github/workflows &&
    grep -Fq "sha256:$(printf '%064d' 1)" "$fixture/shared/outformat/image/chunkah-package.sh" &&
    grep -Fq 'has_changes=true' "$fixture/output"; then
    pass 'non-workflow updates remain publishable without WORKFLOW_PAT'
else
    fail 'non-workflow updates remain publishable without WORKFLOW_PAT'
fi

export COSIGN_URL=https://github.com/sigstore/cosign/releases/download/v3.1.8/cosign-linux-amd64
mkdir "$work/bin"
cat >"$work/bin/curl" <<'EOF'
#!/bin/bash
set -eu
if [[ "${@: -1}" == 'https://api.github.com/repos/sigstore/cosign/releases?per_page=100' ]]; then
    cat <<'JSON'
[
  {"tag_name":"v4.0.0","draft":false,"prerelease":false},
  {"tag_name":"v3.9.0","draft":true,"prerelease":false},
  {"tag_name":"v3.8.0","draft":false,"prerelease":true},
  {"tag_name":"v3.1.8","draft":false,"prerelease":false},
  {"tag_name":"v3.1.6","draft":false,"prerelease":false}
]
JSON
    exit
fi
[[ "${@: -3:1}" == -o && "${@: -1}" == "$COSIGN_URL" ]]
[[ "${COSIGN_DOWNLOAD_FAIL:-false}" != true ]]
printf 'fixture Cosign binary\n' >"${@: -2:1}"
EOF
chmod +x "$work/bin/curl"

fixture="$work/cosign-discovery"
make_fixture "$fixture"
(cd "$fixture" && PATH="$work/bin:$PATH" GH_TOKEN=fixture GITHUB_OUTPUT="$fixture/output" \
    bash -e "$work/check.sh" >"$fixture/log")
if grep -Fxq 'cosign_update=true' "$fixture/output" && grep -Fxq 'cosign_version=v3.1.8' "$fixture/output"; then
    pass 'Cosign discovery selects the newest stable v3 release, not a new major or prerelease'
else
    fail 'Cosign discovery selects the newest stable v3 release, not a new major or prerelease'
fi

fixture="$work/cosign-missing-token"
make_fixture "$fixture"
run_update "$fixture" false false false true
if git -C "$fixture" diff --quiet && grep -Fxq 'has_changes=false' "$fixture/output"; then
    pass 'without WORKFLOW_PAT neither the ISO checksum nor any Cosign workflow pin changes'
else
    fail 'without WORKFLOW_PAT neither the ISO checksum nor any Cosign workflow pin changes'
fi

fixture="$work/cosign-token-present"
make_fixture "$fixture"
run_update "$fixture" true false false true
sha=$(printf 'fixture Cosign binary\n' | sha256sum)
checksums=shared/download/image-checksums.json
pin='cosign-release: "v3.1.8"'
if [[ $(grep -Fc "$pin" "$fixture/.github/workflows/build-images.yml") == 1 &&
      $(grep -Fc "$pin" "$fixture/.github/workflows/forky-publish.yml") == 2 &&
      $(grep -Fc "$pin" "$fixture/.github/workflows/test-install.yml") == 1 ]] &&
    jq -e --arg url "$COSIGN_URL" --arg sha "${sha%% *}" \
        '."cosign-installer" == {version:"3.1.8", url:$url, sha256:$sha}' "$fixture/$checksums" >/dev/null &&
    grep -Fxq 'has_changes=true' "$fixture/output"; then
    pass 'Cosign updates all four workflow pins and the ISO URL, version and checksum'
else
    fail 'Cosign updates all four workflow pins and the ISO URL, version and checksum'
fi

for fault in fetch checksum pin-count extra-pin; do
    fixture="$work/cosign-failed-$fault"
    make_fixture "$fixture"
    case "$fault" in
        checksum) printf '[]\n' >"$fixture/$checksums" ;;
        pin-count) : >"$fixture/.github/workflows/test-install.yml" ;;
        extra-pin) cp "$fixture/.github/workflows/test-install.yml" "$fixture/.github/workflows/extra.yml" ;;
    esac
    git -C "$fixture" add .
    download_fail=false
    if [[ "$fault" == fetch ]]; then download_fail=true; fi
    if COSIGN_DOWNLOAD_FAIL="$download_fail" run_update "$fixture" true false false true >"$fixture/log" 2>&1 ||
        grep -Fxq 'has_changes=true' "$fixture/output" 2>/dev/null ||
        ! git -C "$fixture" diff --quiet; then
        fail "Cosign $fault failure stops the update without changing pins or enabling a PR"
    else
        pass "Cosign $fault failure stops the update without changing pins or enabling a PR"
    fi
done

if grep -A 2 -Fx '      - name: Create image dependency PR' "$WORKFLOW" |
    grep -F "if: success() && steps.update.outputs.has_changes == 'true'" >/dev/null; then
    pass 'pull request creation requires a successful update with an applied change'
else
    fail 'pull request creation requires a successful update with an applied change'
fi

printf '# Results: %d passed, %d failed, %d total\n' "$PASS" "$FAIL" "$((PASS + FAIL))"
[[ $FAIL -eq 0 ]]
