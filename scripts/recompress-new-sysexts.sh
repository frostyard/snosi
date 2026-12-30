#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Recompress, at zstd level 19, each built sysext that is not published yet.
#
# Usage: scripts/recompress-new-sysexts.sh DIR BASE_URL
#
# Every main run builds every sysext, and nearly all of them are published
# already, so repogen skips them (docs/design/sysexts.md). mkosi therefore
# compresses at level 3, and only the files that a user will download get the
# slow level here (ADR-0066).
#
# This reads ext/<name>/SHA256SUMS without its signature. The answer selects
# only the compression: repogen reads the signed list itself and decides what
# to publish. A wrong answer costs a larger download or some CI time, never a
# wrong sysext. When the list cannot be read, the sysext counts as new.
set -euo pipefail
shopt -s nullglob

if (( $# != 2 )); then
  echo "usage: $0 DIR BASE_URL" >&2
  exit 2
fi
dir=$1 base_url=${2%/}

files=("$dir"/*.raw.zst)
if (( ${#files[@]} == 0 )); then
  echo "::error::no .raw.zst sysext in $dir" >&2
  exit 1
fi

tmp=""
trap 'rm -f -- "$tmp"' EXIT

is_published() { # identity: <name>_<version>_<os version>_<arch>
  local sums published
  sums=$(curl -fsS --retry 3 --max-time 30 "$base_url/ext/${1%%_*}/SHA256SUMS") || return 1
  # repogen ignores the compression suffix too.
  published=$(sed -E 's/^[0-9a-f]+ [ *]//; s/\.raw(\.[a-z0-9]+)?$//' <<<"$sums")
  grep -Fxq -- "$1" <<<"$published"
}

new=0
for file in "${files[@]}"; do
  identity=$(basename "$file" .raw.zst)
  if is_published "$identity"; then
    continue
  fi
  before=$(stat -c %s "$file")
  tmp="$file.tmp"
  # The flags of mkosi's own compressor, with another level.
  zstd -q -d --stdout "$file" | zstd -q -19 -T0 --stdout - >"$tmp"
  # What ships must hold the bytes that mkosi built.
  cmp <(zstd -q -d --stdout "$file") <(zstd -q -d --stdout "$tmp")
  mv -- "$tmp" "$file"
  new=$((new + 1))
  echo "$identity: new, $before -> $(stat -c %s "$file") bytes"
done
echo "Recompressed $new of ${#files[@]} sysexts; the others are published already."
