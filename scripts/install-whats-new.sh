#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Install into the mkosi directory output before OCI packaging and signing.
set -euo pipefail
image=${1:?expected image ID}
root=${2:?expected mkosi output directory}
case $image in
    snow|snowfield) ;;
    *) exit 0 ;; # The other products do not ship Snow notes.
esac
os_release="$root/usr/lib/os-release"
[[ -f $os_release ]] || { echo "No assembled image at $root" >&2; exit 1; }
field() { sed -n "s/^$1=//p" "$os_release" | tr -d '"'; }
[[ $(field IMAGE_ID) == "$image" ]] || { echo "Expected $image at $root" >&2; exit 1; }
suite=$(field VERSION_CODENAME)
version=$(field IMAGE_VERSION)
at=()
if [[ $version =~ ^[0-9]{14}$ ]]; then at=(--version "$version"); fi
tmp=$(mktemp)
trap 'rm -f -- "$tmp"' EXIT
node scripts/whats-new.mjs image --image "$image" --suite "$suite" "${at[@]}" >"$tmp"
# Run Git/Node as the checkout owner. Only install needs root in CI.
install_cmd=(install)
if [[ ! -w "$root/usr/share" ]]; then install_cmd=(sudo install); fi
"${install_cmd[@]}" -D -m 0644 -- "$tmp" "$root/usr/share/frostyard/$image.whats-new.json"
