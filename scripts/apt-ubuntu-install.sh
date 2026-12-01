#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Refresh APT metadata and install packages from the runner's signed Ubuntu
# archive and security sources only, with per-invocation configuration.
#
# A GitHub Ubuntu runner also configures third-party repositories such as
# packages.microsoft.com. When one of those answers 403, a plain
# `apt-get update` fails with exit 100 and the step never reaches its test
# (frostyard/snosi#1400). This helper writes a temporary sources
# configuration that keeps only Ubuntu archive/security sources, carrying
# over their stanzas (including Signed-By), and runs both the update and the
# install against it. A failure from a selected Ubuntu source still fails
# the step; no error is masked.
#
# Usage: apt-ubuntu-install.sh PACKAGE...
# Test hook: SNOSI_APT_SOURCE_ROOT overrides the host /etc/apt tree.
set -euo pipefail

if (( $# == 0 )); then
    echo "usage: $0 PACKAGE..." >&2
    exit 2
fi

host_apt=${SNOSI_APT_SOURCE_ROOT:-/etc/apt}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/sources.list.d" "$tmp/lists/partial" "$tmp/cache/archives/partial"
: >"$tmp/sources.list"

# A URI is an Ubuntu source when its host is ubuntu.com or a subdomain of it.
ubuntu_host='(^|\.)ubuntu\.com$'

# awk helper: does any whitespace-separated URI in $1 name an Ubuntu host?
ubuntu_uri_awk='
function ubuntu_uri(uris,   n, i, uri, host, parts) {
    n = split(uris, parts, /[[:space:]]+/)
    for (i = 1; i <= n; i++) {
        uri = parts[i]
        sub(/^[A-Za-z][A-Za-z0-9+.-]*:\/\//, "", uri)
        sub(/\/.*$/, "", uri)
        sub(/^.*@/, "", uri)
        host = uri
        sub(/:[0-9]+$/, "", host)
        if (host ~ want) return 1
    }
    return 0
}
'

# Keep only the deb822 stanzas whose URIs: line names an Ubuntu host. Whole
# stanzas are copied, so Suites:, Components: and Signed-By: stay intact.
shopt -s nullglob
for file in "$host_apt"/sources.list.d/*.sources; do
    out="$tmp/sources.list.d/$(basename "$file")"
    awk -v want="$ubuntu_host" "$ubuntu_uri_awk"'
        /^[[:space:]]*$/ { flush(); next }
        {
            block = block $0 "\n"
            if ($0 ~ /^URIs:/ && ubuntu_uri(substr($0, 6))) keep = 1
        }
        function flush() {
            if (block != "" && keep) print block
            block = ""
            keep = 0
        }
        END { flush() }
    ' "$file" >"$out"
    [ -s "$out" ] || rm -f "$out"
done

# Keep only one-line entries (`deb ... URI ...`) whose URI is an Ubuntu host,
# from sources.list and any legacy sources.list.d/*.list file.
for file in "$host_apt"/sources.list.d/*.list "$host_apt"/sources.list; do
    [ -f "$file" ] || continue
    awk -v want="$ubuntu_host" "$ubuntu_uri_awk"'
        /^[[:space:]]*(#|$)/ { next }
        {
            for (i = 2; i <= NF; i++) {
                if ($i ~ /^[A-Za-z][A-Za-z0-9+.-]*:\/\//) {
                    if (ubuntu_uri($i)) print
                    next
                }
            }
        }
    ' "$file" >>"$tmp/sources.list"
done

if ! grep -rqs 'ubuntu\.com' "$tmp/sources.list" "$tmp/sources.list.d"; then
    echo "apt-ubuntu-install: no signed Ubuntu APT source found under $host_apt" >&2
    exit 1
fi

apt_opts=(
    -o "Dir::Etc::SourceList=$tmp/sources.list"
    -o "Dir::Etc::SourceParts=$tmp/sources.list.d"
    -o "Dir::State::Lists=$tmp/lists"
    -o "Dir::Cache=$tmp/cache"
    -o APT::Sandbox::User=root
)

apt-get update "${apt_opts[@]}"
apt-get install -y "${apt_opts[@]}" "$@"
