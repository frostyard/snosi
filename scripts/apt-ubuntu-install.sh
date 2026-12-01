#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Refresh APT metadata and install packages from the GitHub Ubuntu runner's
# own signed Ubuntu source file, with source fragments disabled for both
# calls.
#
# The runner image also configures third-party repositories such as
# packages.microsoft.com. When one of those answers 403, a plain
# `apt-get update` fails with exit 100 and the step never reaches its test
# (frostyard/snosi#1400). GitHub's configure-apt-sources.sh writes the Ubuntu
# archive, updates, backports and security stanzas (Signed-By included) to
# /etc/apt/sources.list.d/ubuntu.sources for Ubuntu 24.04 and later, so this
# helper exposes that one file as apt's only source part and ignores every
# other fragment. It parses nothing.
#
# Both calls keep apt's default unprivileged download user (`_apt`): only the
# source list is scoped, not the list or cache directories, and no
# APT::Sandbox override is passed. `--error-on=any` makes the refresh fail on
# any selected-source download error; an install failure still fails the step.
#
# Usage: apt-ubuntu-install.sh PACKAGE...
# Test hook: SNOSI_APT_SOURCE_ROOT overrides the host /etc/apt tree.
set -euo pipefail

if (( $# == 0 )); then
    echo "usage: $0 PACKAGE..." >&2
    exit 2
fi

host_apt=${SNOSI_APT_SOURCE_ROOT:-/etc/apt}
ubuntu_sources=$host_apt/sources.list.d/ubuntu.sources
if [[ ! -f $ubuntu_sources ]]; then
    echo "apt-ubuntu-install: $ubuntu_sources is missing; this helper only" \
        "supports the GitHub Ubuntu runner layout (24.04 and later)" >&2
    exit 1
fi

# apt only reads this directory; it is never a download or cache target, so
# _apt needs no access to it and the default sandbox stays in place.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/sources.list.d"
ln -s "$ubuntu_sources" "$tmp/sources.list.d/ubuntu.sources"

apt_opts=(
    -o Dir::Etc::SourceList=/dev/null
    -o "Dir::Etc::SourceParts=$tmp/sources.list.d"
)

apt-get update --error-on=any "${apt_opts[@]}"
apt-get install -y "${apt_opts[@]}" "$@"
