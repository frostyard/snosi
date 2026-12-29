#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Usage: check-published-kernel.sh <registry/image (untagged)> <candidate-rootfs>
set -euo pipefail

image=$1
profile=${image##*/}
case $profile in
    snow | floe | sundog) ;;
    *) echo "Kernel publication guard does not cover $image." >&2; exit 1 ;;
esac
exceptions=$(dirname "${BASH_SOURCE[0]}")/allowed-downgrades

kernel_version() {
    # Use the installed ABI package, not the meta-package or the build host's
    # uname. Both root filesystems carry the immutable deployment snapshot.
    local db=$1/usr/lib/sysimage/dpkg version
    [[ -r $db/status ]] || return 1
    version=$(dpkg-query --admindir="$db" -W \
        -f='${db:Status-Status}\t${Package}\t${Version}\n' 'linux-image-[0-9]*-amd64' |
        awk '$1 == "installed" { print $3 }') || return 1
    [[ -n $version && $version != *$'\n'* ]] || return 1
    dpkg --validate-version "$version" || return 1
    printf '%s\n' "$version"
}

candidate=$(kernel_version "$2") || {
    echo "Cannot determine the candidate Debian kernel for $image." >&2
    exit 1
}
# Pull the current tag, then mount that exact image ID without running it.
# Failure to resolve or read latest is not permission to publish.
published_id=$(podman pull --policy always --quiet "$image:latest") || {
    echo "Cannot read $image:latest to check for a kernel downgrade." >&2
    exit 1
}
trap 'podman image rm "$image:latest" >/dev/null' EXIT
published_root=$(podman image mount "$published_id")
trap 'podman image unmount "$published_id" >/dev/null; podman image rm "$image:latest" >/dev/null' EXIT
published=$(kernel_version "$published_root") || {
    echo "Cannot determine the published Debian kernel in $image:latest." >&2
    exit 1
}

if dpkg --compare-versions "$candidate" lt "$published"; then
    if ! grep -Fxq -- "$profile $published $candidate" "$exceptions"; then
        echo "Refusing to publish $image: the Debian kernel would downgrade from $published in :latest to $candidate. A reviewed exception in shared/kernel/backports/allowed-downgrades is required." >&2
        exit 1
    fi
    echo "Allowing the reviewed $image kernel downgrade from $published to $candidate."
else
    echo "$image kernel $candidate is not older than $published in :latest."
fi
