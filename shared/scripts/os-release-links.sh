#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Set only public links on the build root. Run before Forky's dracut copies
# links to initrd-release (Trixie's dracut omits them). On both suites, ukify
# embeds the rootfs copy as .osrel. The base and installer use the finalize hook.
set -euo pipefail

root=${BUILDROOT:?}
product=${SUBIMAGE:-${IMAGE_ID:?}}
case $product in
    base|snow|snowfield|floe|sundog) home="https://frostyard.org/$product/" ;;
    *) home="https://frostyard.org/" ;; # the installer and unlisted builds
esac
# The public Discussions board has no support answers; link to the docs.
links=(
    "HOME_URL=\"$home\""
    'DOCUMENTATION_URL="https://frostyard.org/docs/"'
    'SUPPORT_URL="https://frostyard.org/docs/"'
    'BUG_REPORT_URL="https://github.com/frostyard/snosi/issues"'
)
keys='^[[:blank:]]*(HOME_URL|DOCUMENTATION_URL|SUPPORT_URL|BUG_REPORT_URL)[[:blank:]]*='

check_only=false
case ${1:-} in
    ''|final) ;; # mkosi passes 'final' to postinstall hooks
    --check) check_only=true ;;
    *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac

update_and_check() {
    local file=$1 actual line
    local -a original kept=()
    if [[ ! -f $file || -L $file ]]; then
        echo "Expected a regular os-release file: $file" >&2
        return 1
    fi
    if ! $check_only; then
        mapfile -t original < "$file"
        for line in "${original[@]}"; do
            [[ $line =~ $keys ]] || kept+=("$line")
        done
        printf '%s\n' "${kept[@]}" "${links[@]}" > "$file"
    fi
    if ! actual=$(grep -E "$keys" "$file") || [[ $actual != "$(printf '%s\n' "${links[@]}")" ]]; then
        echo "Missing, stale or duplicate Frostyard links in $file" >&2
        return 1
    fi
    if grep -qi 'debian\.org' "$file"; then
        echo "Unexpected Debian link in $file" >&2
        return 1
    fi
}

update_and_check "$root/usr/lib/os-release"
# /etc takes precedence in consumers such as ChairLift and GLib. Debian ships
# this as a relative link; do not replace it or accidentally follow a host path.
etc_release=$root/etc/os-release
if [[ -L $etc_release ]]; then
    case $(readlink "$etc_release") in
        ../usr/lib/os-release|/usr/lib/os-release) ;;
        *) echo "Unexpected os-release symlink: $etc_release" >&2; exit 1 ;;
    esac
elif [[ -e $etc_release ]]; then
    update_and_check "$etc_release"
fi
