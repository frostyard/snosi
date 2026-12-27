#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
# Exercise the hook actually registered for the Snow composition.
conf="$repo/shared/composition/snow/mkosi.conf"
hook=$(sed -n 's|^FinalizeScripts=%D/\(shared/snow/finalize/boot-menu-name\.finalize\)$|\1|p' "$conf")
[[ -n "$hook" ]] || { echo 'Snow boot title finalizer is not wired' >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export BUILDROOT="$work/root"
release="$BUILDROOT/usr/lib/os-release"
mkdir -p "$(dirname "$release")"

fixture() {
    local version=$1 suite=$2 product=$3 title=${4:-Snow Linux}
    cat <<EOF
PRETTY_NAME="$title"
NAME="Snow Linux"
ID="$product"
ID_LIKE=debian
VERSION_ID="$suite"
IMAGE_ID="$product"
IMAGE_VERSION="$version"
SYSEXT_LEVEL="1.0"
EOF
}

# The installed and rollback entries share a suite version, and can even
# share a kernel. Check two builds per suite using the same fields bootc
# 1.17.5 reads from the UKI .osrel section. This does not run bootc.
for suite in 13 14; do
    titles=()
    for version in 20261223120000 20261224120000; do
        fixture "$version" "$suite" snow >"$release"
        IMAGE_ID=snow IMAGE_VERSION="$version" "$repo/$hook"
        title=$(
            # shellcheck disable=SC1090,SC2153
            source "$release"
            printf '%s %s' "$PRETTY_NAME" "$VERSION_ID"
        )
        if [[ "$title" != "Snow Linux (build $version) $suite" ]]; then
            printf 'Wrong boot title for %s: %s\n' "$version" "$title" >&2
            exit 1
        fi
        titles+=("$title")
        # All identity and sysext matching fields must stay byte-for-byte.
        diff -u <(fixture "$version" "$suite" snow "Snow Linux (build $version)") "$release"
    done
    [[ ${titles[0]} != "${titles[1]}" ]]
done

# Snowfield uses the same composition. Custom and unversioned local Snow
# builds must not acquire a bogus build label.
for scenario in 'snowfield 20261224120000' 'snow dev-build' 'snow'; do
    read -r product version <<<"$scenario"
    fixture "$version" 13 "$product" >"$release"
    IMAGE_ID="$product" IMAGE_VERSION="$version" "$repo/$hook"
    diff -u <(fixture "$version" 13 "$product") "$release"
done
printf 'PASS: Snow boot titles name each numeric build without changing identity fields\n'
