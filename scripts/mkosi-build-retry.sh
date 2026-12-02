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
# followed by mkosi's "returned non-zero exit code 100". A second failure
# propagates. Any other status or E: line, a missing or reordered terminal
# summary, a later fatal line, a broken output capture, or a failed cleanup
# means no retry. Cleanup is `mkosi clean` with the same configuration and no
# force flags, so it removes only this invocation's build outputs and leaves
# the shared caches and tools tree alone.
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
  local status=$1 log_file=$2 line
  (( status == 100 )) || return 1
  [[ -s $log_file ]] || return 1

  local errors
  errors=$(grep -E '^E: ' "$log_file" || true)
  [[ -n $errors ]] || return 1

  local summary_seen=0 archive_errors=0
  while IFS= read -r line; do
    if [[ $line == 'E: Unable to fetch some archives, maybe run apt update or try with --fix-missing?' ]]; then
      (( summary_seen == 0 )) || return 1
      summary_seen=1
      continue
    fi

    # A fatal line before the terminal summary is not the observed sequence;
    # a fatal line after it means a later, unrelated cause.
    (( summary_seen == 0 )) || return 1

    case $line in
      "E: Failed to fetch https://deb.debian.org/debian/"*"OpenSSL system call error:"*"Connection reset by peer"*) ;;
      "E: Failed to fetch https://deb.debian.org/debian/"*"OpenSSL system call error:"*"Broken pipe"*) ;;
      *) return 1 ;;
    esac
    archive_errors=$((archive_errors + 1))
  done <<<"$errors"

  (( summary_seen == 1 && archive_errors > 0 )) || return 1
  grep -Eq 'returned non-zero exit code 100\.?$' "$log_file"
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
