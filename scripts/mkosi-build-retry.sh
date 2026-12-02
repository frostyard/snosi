#!/usr/bin/env bash
# Retry one mkosi build after a terminal Debian archive transport failure.
#
# Usage: scripts/mkosi-build-retry.sh mkosi BUILD-ARGS... build
#
# APT already retries transient errors, but the observed terminal failures
# were:
#   E: Failed to fetch https://deb.debian.org/... OpenSSL ... Connection reset by peer
#   E: Failed to fetch https://deb.debian.org/... OpenSSL ... Broken pipe
#   E: Unable to fetch some archives, maybe run apt update or try with --fix-missing?
# A second failure propagates. Any other E: line, an interrupted exit, or a
# failed cleanup means no retry. Cleanup is `mkosi clean` with the same
# configuration and no force flags, so it removes only this invocation's build
# outputs and leaves the shared caches and tools tree alone.
set -euo pipefail

if (( $# < 3 )) || [[ ${!#} != build ]]; then
  echo "usage: $0 mkosi BUILD-ARGS... build" >&2
  exit 2
fi

command=("$@")
log=$(mktemp)
clean_log=$(mktemp)
trap 'rm -f "$log" "$clean_log"' EXIT

run_build() {
  local log_file=$1
  shift
  set +e
  "$@" 2>&1 | tee "$log_file"
  local status=${PIPESTATUS[0]}
  return "$status"
}

is_retryable_transport_failure() {
  local status=$1 log_file=$2 line
  (( status != 0 )) || return 1
  (( status < 128 )) || return 1

  local errors
  errors=$(grep -E '^E: ' "$log_file" || true)
  [[ -n $errors ]] || return 1

  while IFS= read -r line; do
    case $line in
      'E: Unable to fetch some archives, maybe run apt update or try with --fix-missing?')
        ;;
      E:\ Failed\ to\ fetch\ https://deb.debian.org/*)
        [[ $line == *'Connection reset by peer'* || $line == *'Broken pipe'* ]] || return 1
        ;;
      *)
        return 1
        ;;
    esac
  done <<<"$errors"

  grep -Eq '^E: Failed to fetch https://deb\.debian\.org/.*(Connection reset by peer|Broken pipe)' "$log_file"
}

set +e
run_build "$log" "${command[@]}"
status=$?
set -e
if (( status == 0 )); then
  exit 0
fi

if ! is_retryable_transport_failure "$status" "$log"; then
  exit "$status"
fi

clean=("${command[@]:0:$((${#command[@]} - 1))}" clean)
echo "mkosi build: retrying once after a terminal Debian archive transport failure" >&2
if ! run_build "$clean_log" "${clean[@]}"; then
  echo "mkosi build: cleanup failed; not retrying" >&2
  exit "$status"
fi

run_build "$log" "${command[@]}"
exit $?
