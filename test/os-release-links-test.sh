#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
hook=$repo/shared/scripts/os-release-links.sh
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/usr/lib" "$root/etc"
os_release=$root/usr/lib/os-release
etc_release=$root/etc/os-release
ln -s ../usr/lib/os-release "$etc_release"
export BUILDROOT=$root
unset SUBIMAGE

for suite_version in trixie:13 forky:14; do
    suite=${suite_version%:*}
    version=${suite_version#*:}
    for product in base snow snowfield floe sundog firn-installer; do
        unset SUBIMAGE
        IMAGE_ID=$product
        if [[ $product == base ]]; then
            # The dependency inherits the bootc profile's IMAGE_ID.
            SUBIMAGE=base
            export SUBIMAGE
            IMAGE_ID=snow
        fi
        export IMAGE_ID
        identity=$(printf '%s\n' "ID=\"$product\"" ID_LIKE=debian "VERSION_ID=\"$version\"" \
            "VERSION_CODENAME=$suite" 'SYSEXT_LEVEL="1.0"' "IMAGE_ID=\"$IMAGE_ID\"" \
            'IMAGE_VERSION="20261229123456"' 'IMAGE_FUTURE=fixture' 'OTHER=unchanged')
        # Existing, missing (DOCUMENTATION_URL) and duplicate keys, plus a
        # non-link line with no final newline.
        printf '%s\n' 'HOME_URL="https://www.debian.org/"' \
            'SUPPORT_URL=https://www.debian.org/support' \
            ' BUG_REPORT_URL=https://bugs.debian.org/' \
            'BUG_REPORT_URL="https://old.example/issues"' > "$os_release"
        printf '%s' "$identity" >> "$os_release"
        case $product in
            base|firn-installer) "$hook" ;; # mkosi finalize
            *) "$hook" final ;; # mkosi postinstall
        esac
        home="https://frostyard.org/$product/"
        [[ $product != firn-installer ]] || home=https://frostyard.org/
        diff -u <(printf '%s\n' "$identity" "HOME_URL=\"$home\"" \
            'DOCUMENTATION_URL="https://frostyard.org/docs/"' \
            'SUPPORT_URL="https://frostyard.org/docs/"' \
            'BUG_REPORT_URL="https://github.com/frostyard/snosi/issues"') "$etc_release"
        [[ $(readlink "$etc_release") == ../usr/lib/os-release ]]
        "$hook" --check
        before=$(cat "$os_release")
        "$hook"
        [[ $(cat "$os_release") == "$before" ]]
    done
done

# A separate /etc copy also needs repair. The guard rejects stale links even
# outside the four managed keys, and never follows arbitrary symlinks.
rm "$etc_release"
printf 'ID=debian\nHOME_URL=https://www.debian.org/\n' > "$etc_release"
if "$hook" --check; then echo 'The check accepted a stale /etc copy' >&2; exit 1; fi
"$hook"
"$hook" --check
grep -qx 'ID=debian' "$etc_release"
printf 'PRIVACY_POLICY_URL=https://www.debian.org/legal/\n' >> "$os_release"
if "$hook" --check; then echo 'The check accepted a leftover Debian URL' >&2; exit 1; fi
sed -i '/^PRIVACY_POLICY_URL=/d' "$os_release"
printf 'HOME_URL=https://frostyard.org/\n' >> "$os_release"
if "$hook" --check; then echo 'The check accepted a duplicate link' >&2; exit 1; fi
"$hook"
rm "$etc_release"
ln -s /etc/passwd "$etc_release"
if "$hook" --check; then echo 'The check accepted an unexpected symlink' >&2; exit 1; fi

echo 'os-release links: PASS'
