#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fixtures for scripts/recompress-new-sysexts.sh. A file:// URL stands in for
# the public repository, so the real curl and zstd run: no network, no root.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$root/scripts/recompress-new-sysexts.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

PASS=0
FAIL=0
ok() { # description command...
    local description=$1
    shift
    if "$@"; then
        printf 'ok - %s\n' "$description"; PASS=$((PASS + 1))
    else
        printf 'not ok - %s\n' "$description" >&2; FAIL=$((FAIL + 1))
    fi
}
absent() { [[ ! -e $1 ]]; }
fails() { ! "$@" >/dev/null 2>&1; }

dir="$work/sysexts" repo="$work/repo"
mkdir -p "$dir"
# Text that level 19 packs tighter than level 3.
seq 1 200000 | awk '{ print $1 * 7919 % 100003, "sysext payload line", $1 % 977 }' >"$work/payload"

add() { # file name
    zstd -q -3 --stdout "$work/payload" >"$dir/$1"
}
list() { # sysext name, then the file names that its SHA256SUMS lists
    local name=$1 file
    shift
    mkdir -p "$repo/ext/$name"
    for file in "$@"; do
        printf '%064d  %s\n' 0 "$file"
    done >"$repo/ext/$name/SHA256SUMS"
}

add 'docker_5+29.9.3-1~debian.13~trixie+r1_13_x86-64.raw.zst'
list docker 'docker_5+29.9.3-1~debian.13~trixie+r1_13_x86-64.raw.zst'
# Published uncompressed, before .raw.zst: the same identity.
add nix_2.30.0_13_x86-64.raw.zst
list nix nix_2.30.0_13_x86-64.raw
# Another version, and the same version for the other suite.
add incus_1-7.1_13_x86-64.raw.zst
list incus incus_1-7.0_13_x86-64.raw.zst incus_1-7.1_14_x86-64.raw.zst
# Dots in a version are not a pattern.
add edge_1.2.3_13_x86-64.raw.zst
list edge edge_1x2x3_13_x86-64.raw.zst
# Never published: no list at all.
add pods_0.1.0_13_x86-64.raw.zst
printf 'not a sysext\n' >"$dir/notes.txt"
cp -a "$dir" "$work/before"

out=$("$script" "$dir" "file://$repo/" 2>"$work/err")

same() { cmp -s "$dir/$1" "$work/before/$1"; }
smaller() { (($(stat -c %s "$dir/$1") < $(stat -c %s "$work/before/$1"))); }
same_payload() { cmp -s <(zstd -q -d --stdout "$dir/$1") "$work/payload"; }

ok 'a published sysext keeps its bytes' same 'docker_5+29.9.3-1~debian.13~trixie+r1_13_x86-64.raw.zst'
ok 'a sysext published as .raw counts as published' same nix_2.30.0_13_x86-64.raw.zst
for file in incus_1-7.1_13_x86-64.raw.zst edge_1.2.3_13_x86-64.raw.zst pods_0.1.0_13_x86-64.raw.zst; do
    ok "$file is new and gets smaller" smaller "$file"
    ok "$file holds the same image" same_payload "$file"
done
ok 'the summary counts the new sysexts' grep -Fqx 'Recompressed 3 of 5 sysexts; the others are published already.' <<<"$out"
ok 'another file stays' same notes.txt
ok 'no temporary file stays' absent "$dir/pods_0.1.0_13_x86-64.raw.zst.tmp"

mkdir "$work/empty"
ok 'a directory without a sysext fails' fails "$script" "$work/empty" "file://$repo"
ok 'a missing argument fails' fails "$script" "$dir"
mkdir "$work/broken"
printf 'not zstd\n' >"$work/broken/pods_0.1.0_13_x86-64.raw.zst"
ok 'a broken sysext fails' fails "$script" "$work/broken" "file://$repo"
ok 'a broken sysext leaves no temporary file' absent "$work/broken/pods_0.1.0_13_x86-64.raw.zst.tmp"

printf '# Results: %d passed, %d failed\n' "$PASS" "$FAIL"
((FAIL == 0))
