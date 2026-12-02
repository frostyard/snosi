#!/usr/bin/env bash
# Retry one mkosi build after a terminal Debian archive transport failure.
#
# Usage: scripts/mkosi-build-retry.sh mkosi BUILD-ARGS... build
#
# APT already retries transient errors, but the observed terminal failures
# were exactly:
#   E: Failed to fetch https://deb.debian.org/debian/... OpenSSL ... Connection reset by peer
#   E: Failed to fetch https://deb.debian.org/debian/... OpenSSL ... Broken pipe
#   E: Unable to fetch some archives, maybe run apt update or try with --fix-missing?
# followed by mkosi's own "apt-get ... install ..." footer with exit code 100.
# A second failure propagates. Any other status or E: line, a missing or
# reordered terminal summary, a later fatal line, a broken output capture, or
# a failed cleanup means no retry.
#
# Trigger scope is deliberately narrow: only a package archive under
# https://deb.debian.org/debian/pool/ ending in .deb. debian-security,
# repository metadata (dists/InRelease), other hosts and other Debian paths
# are excluded.
#
# Cleanup is non-forced `mkosi clean` with the same configuration. It invokes
# the repository's mkosi.clean, which empties this job's output/ tree,
# including output/mkosi.tools and any output-local tools caches/manifest, so
# a retry may rebuild the tools tree. The separate configured CacheDirectory
# (mkosi.cache) remains untouched.
set -euo pipefail

if (( $# < 3 )) || [[ ${!#} != build ]]; then
  echo "usage: $0 mkosi BUILD-ARGS... build" >&2
  exit 2
fi

command=("$@")
log=$(mktemp)
clean_log=$(mktemp)
trap 'rm -f "$log" "$clean_log"' EXIT

build_status=0
tee_status=0

run_build() {
  local log_file=$1
  shift
  "$@" 2>&1 | tee "$log_file"
  build_status=${PIPESTATUS[0]} tee_status=${PIPESTATUS[1]:-1}
  return 0
}

is_retryable_transport_failure() {
  local status=$1 log_file=$2 entry line
  (( status == 100 )) || return 1
  [[ -s $log_file ]] || return 1

  local summary='E: Unable to fetch some archives, maybe run apt update or try with --fix-missing?'
  local summaries summary_line summary_count
  summaries=$(grep -n -F -x -- "$summary" "$log_file" || true)
  summary_count=$(printf '%s\n' "$summaries" | grep -c . || true)
  (( summary_count == 1 )) || return 1
  summary_line=${summaries%%:*}

  local errors
  errors=$(grep -nE '^E: ' "$log_file" || true)
  [[ -n $errors ]] || return 1

  local archive_errors=0 line_number
  while IFS= read -r entry; do
    line_number=${entry%%:*}
    line=${entry#*:}
    if [[ $line == "$summary" ]]; then
      (( line_number == summary_line )) || return 1
      continue
    fi

    # The terminal summary must be the last E: line.
    (( line_number < summary_line )) || return 1

    case $line in
      "E: Failed to fetch https://deb.debian.org/debian/pool/"*".deb  OpenSSL system call error:"*"Connection reset by peer"*) ;;
      "E: Failed to fetch https://deb.debian.org/debian/pool/"*".deb  OpenSSL system call error:"*"Broken pipe"*) ;;
      *) return 1 ;;
    esac
    archive_errors=$((archive_errors + 1))
  done <<<"$errors"

  (( archive_errors > 0 )) || return 1

  local footers footer_count footer_line footer_text
  footers=$(grep -nE 'returned non-zero exit code' "$log_file" || true)
  footer_count=$(printf '%s\n' "$footers" | grep -c . || true)
  (( footer_count == 1 )) || return 1
  footer_line=${footers%%:*}
  footer_text=${footers#*:}
  (( footer_line > summary_line )) || return 1
  [[ $footer_text =~ ^‣\ \[[^]]+\]\ \"apt-get\ .*\ install\ .*\"\ returned\ non-zero\ exit\ code\ 100\.$ ]] || return 1

  # mkosi's post-failure diagnostic is the only allowed line after the footer;
  # a second failure footer or any other fatal output must not retry.
  local trailing
  trailing=$(sed -n "$((footer_line + 1)),\$p" "$log_file")
  while IFS= read -r line; do
    [[ -z $line ]] && continue
    [[ $line =~ ^‣\ \[[^]]+\]\ \(sandbox\ command\ omitted,\ rerun\ with\ --debug\ to\ see\ the\ full\ sandbox\ command\.\)$ ]] || return 1
  done <<<"$trailing"
}

set +e
run_build "$log" "${command[@]}"
set -e

if (( tee_status != 0 )); then
  echo "mkosi build: output capture failed (tee exit $tee_status); not retrying" >&2
  exit "$build_status"
fi

if (( build_status == 0 )); then
  exit 0
fi

if ! is_retryable_transport_failure "$build_status" "$log"; then
  exit "$build_status"
fi

clean=("${command[@]:0:$((${#command[@]} - 1))}" clean)
original_status=$build_status
echo "mkosi build: retrying once after a terminal Debian archive transport failure" >&2
set +e
run_build "$clean_log" "${clean[@]}"
set -e
if (( build_status != 0 || tee_status != 0 )); then
  echo "mkosi build: cleanup failed; not retrying" >&2
  exit "$original_status"
fi

set +e
run_build "$log" "${command[@]}"
set -e
exit "$build_status"
