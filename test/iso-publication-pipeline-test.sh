#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Non-root fixture for the retained installer ISO candidate/verify/promote
# pipeline. An ephemeral signing key and localhost origin never touch R2.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
publish="$root/shared/native-ab/publish"
for cmd in jq python3 sha256sum git gpg gpgv curl; do
    command -v "$cmd" >/dev/null || { echo "missing $cmd" >&2; exit 1; }
done

work=$(mktemp -d /var/tmp/iso-publication-pipeline.XXXXXX)
server_pid=""; cold_pid=""; ignore_pid=""; reset_pid=""; dead_pid=""; stall_pid=""
cleanup() {
    for pid in "$server_pid" "$cold_pid" "$ignore_pid" "$reset_pid" "$dead_pid" "$stall_pid"; do
        [[ -z $pid ]] || kill "$pid" 2>/dev/null || true
    done
    rm -rf "$work"
}
trap cleanup EXIT

pass=0
check() { # description command...
    local description=$1
    shift
    if "$@"; then
        pass=$((pass + 1))
        echo "ok $pass - $description"
    else
        echo "not ok - $description" >&2
        exit 1
    fi
}
reject() { # description command...
    local description=$1
    shift
    if "$@" >"$work/rejected.log" 2>&1; then
        echo "not ok - $description (unexpected success)" >&2
        exit 1
    fi
    pass=$((pass + 1))
    echo "ok $pass - $description"
}

key_home="$work/gnupg"
mkdir -m 700 "$key_home"
passphrase_file="$work/passphrase"
printf '%s' 'throwaway-iso-publication-fixture' >"$passphrase_file"
chmod 600 "$passphrase_file"
GNUPGHOME="$key_home" gpg --batch --pinentry-mode loopback \
    --passphrase-file "$passphrase_file" --quick-generate-key \
    'iso-publication-fixture <iso@invalid>' ed25519 sign 0 >/dev/null 2>&1
pubring="$work/pubring.gpg"
secret="$work/secret.asc"
GNUPGHOME="$key_home" gpg --batch --export -o "$pubring"
GNUPGHOME="$key_home" gpg --batch --pinentry-mode loopback \
    --passphrase-file "$passphrase_file" --armor --export-secret-keys \
    -o "$secret" 'iso@invalid'
signing=(--signing-key "$secret" --passphrase-file "$passphrase_file" --pubring "$pubring")

v1=20260301000000
v2=20260302000000
iso1="$work/snosi-installer_${v1}_x86-64.iso"
iso2="$work/snosi-installer_${v2}_x86-64.iso"
# Larger than 8192 bytes so verify-remote probes two non-overlapping ranges.
python3 - "$iso1" "$iso2" <<'PY'
from pathlib import Path
import sys
for n, filename in enumerate(sys.argv[1:], 1):
    Path(filename).write_bytes(bytes(range(256)) * (40 + n))
PY
reject 'prepare refuses incorrectly named ISO' \
    "$publish/prepare-iso-publication.sh" "$iso1" "$v2" "$work/bad"
reject 'prepare refuses malformed version' \
    "$publish/prepare-iso-publication.sh" "$iso1" 123 "$work/bad"
firn_version='2:42.9~rc1-1+test1'
manifest="$work/firn-installer.manifest"
jq -n --arg version "$firn_version" '{manifest_version: 1, config: {name: "firn-installer"}, packages: [
    {type: "deb", name: "frostyard-firn-gui", version: "42.8"},
    {type: "deb", name: "frostyard-firn", version: $version}
]}' >"$manifest"
"$publish/prepare-iso-publication.sh" "$iso1" "$v1" "$work/one" "$manifest" >/dev/null
"$publish/prepare-iso-publication.sh" "$iso2" "$v2" "$work/two" "$manifest" >/dev/null
"$publish/prepare-iso-publication.sh" "$iso2" "$v2" "$work/no-manifest" "$work/missing.manifest" >"$work/no-manifest.log" 2>&1
check 'missing build manifest warns without blocking ISO preparation' \
    grep -q '^::warning::Could not read frostyard-firn version' "$work/no-manifest.log"
check 'build package metadata is not guessed if the manifest is missing' \
    jq -e '.firn_version == ""' "$work/no-manifest/publication-info.json"
check 'flat ISO namespace is recorded in publication-info.json' \
    jq -e '.dest_path == "isos/native/v1" and .channel == "snosi-installer"' "$work/one/publication-info.json"
check 'prepared ISO checksum validates' \
    bash -c 'cd "$1" && sha256sum -c SHA256SUMS' _ "$work/one"

dest="$work/origin"
mkdir -p "$dest"
# Bind only localhost; choose distinct OS-allocated ports for each origin.
ports=$(python3 - <<'PY'
import socket
sockets = [socket.socket() for _ in range(6)]
try:
    for sock in sockets:
        sock.bind(('127.0.0.1', 0))
    print(*(sock.getsockname()[1] for sock in sockets))
finally:
    for sock in sockets:
        sock.close()
PY
)
read -r port ignore_port cold_port reset_port dead_port stall_port <<< "$ports"
python3 "$root/test/lib/range-http-server.py" "$port" "$dest" >"$work/server.log" 2>&1 &
server_pid=$!
base="http://127.0.0.1:$port/isos/native/v1"
ready=0
for _ in {1..30}; do
    if curl -fsS --max-time 2 "http://127.0.0.1:$port/" -o /dev/null 2>/dev/null; then
        ready=1
        break
    fi
    sleep 0.1
done
check 'local HTTP origin responds' test "$ready" -eq 1
check 'local Range-capable origin started' kill -0 "$server_pid"

"$publish/publish-candidate.sh" "$work/one" "$dest" >/dev/null
candidate="$dest/isos/native/v1/.candidate/$v1/$(basename "$iso1")"
check 'candidate is under the flat installer namespace' test -f "$candidate"
check 'candidate has immutable cache metadata' \
    grep -q immutable "$candidate.meta.json"
check 'ISO candidate verifies by size, hash and two HTTP ranges' \
    timeout 120 "$publish/verify-remote.sh" "$work/one" "$base"

printf 'X' | dd of="$candidate" bs=1 seek=0 count=1 conv=notrunc status=none
reject 'tampered ISO candidate fails remote verification' \
    timeout 120 "$publish/verify-remote.sh" "$work/one" "$base"
"$publish/publish-candidate.sh" "$work/one" "$dest" >/dev/null

# Force an origin that persistently returns HTTP 200 to Range, then model the
# cold CDN response that returns 200 only once before correctly returning 206.
python3 "$root/test/lib/range-http-server.py" "$ignore_port" "$dest" --ignore-ranges \
    >"$work/ignored.log" 2>&1 & ignore_pid=$!
for _ in {1..30}; do
    curl -fsS --max-time 2 "http://127.0.0.1:$ignore_port/" -o /dev/null 2>/dev/null && break
    sleep 0.1
done
check 'ignored-Range origin started' kill -0 "$ignore_pid"
reject 'persistent HTTP 200 for Range fails closed' \
    timeout 120 env PUBLISH_HTTP_RANGE_ATTEMPTS=2 PUBLISH_HTTP_RANGE_RETRY_DELAY=0 \
    "$publish/verify-remote.sh" "$work/one" "http://127.0.0.1:$ignore_port/isos/native/v1"
check 'ignored-Range failure reports HTTP 200' grep -q 'server ignored Range.*HTTP 200' "$work/rejected.log"

python3 "$root/test/lib/range-http-server.py" "$cold_port" "$dest" --ignore-first-ranges 1 \
    >"$work/cold.log" 2>&1 & cold_pid=$!
for _ in {1..30}; do
    curl -fsS --max-time 2 "http://127.0.0.1:$cold_port/" -o /dev/null 2>/dev/null && break
    sleep 0.1
done
check 'cold-Range origin started' kill -0 "$cold_pid"
check 'cold origin recovers after the first ignored Range' \
    timeout 120 env PUBLISH_HTTP_RANGE_ATTEMPTS=4 PUBLISH_HTTP_RANGE_RETRY_DELAY=0 \
    "$publish/verify-remote.sh" "$work/one" "http://127.0.0.1:$cold_port/isos/native/v1"

# Abort a full GET mid-body (transport reset, not a Range verdict) once per
# object, then on every attempt: the first must be retried into success, the
# second must still fail closed after the retry budget is spent.
python3 "$root/test/lib/range-http-server.py" "$reset_port" "$dest" --reset-first-gets 2 \
    >"$work/reset.log" 2>&1 & reset_pid=$!
for _ in {1..30}; do
    curl -fsS --max-time 2 "http://127.0.0.1:$reset_port/" -o /dev/null 2>/dev/null && break
    sleep 0.1
done
check 'transient-reset origin started' kill -0 "$reset_pid"
python3 "$root/test/lib/range-http-server.py" "$dead_port" "$dest" --reset-first-gets 1000 \
    >"$work/dead.log" 2>&1 & dead_pid=$!
for _ in {1..30}; do
    curl -fsS --max-time 2 "http://127.0.0.1:$dead_port/" -o /dev/null 2>/dev/null && break
    sleep 0.1
done
check 'persistent-reset origin started' kill -0 "$dead_pid"
check 'transient connection reset during full GET is retried' \
    timeout 120 env PUBLISH_HTTP_GET_RETRIES=3 \
    "$publish/verify-remote.sh" "$work/one" "http://127.0.0.1:$reset_port/isos/native/v1"
check 'transient-reset origin aborted exactly 2 full GETs' \
    test "$(grep -c '^reset GET ' "$work/reset.log")" -eq 2
reject 'persistent connection reset fails closed' \
    timeout 120 env PUBLISH_HTTP_GET_RETRIES=1 \
    "$publish/verify-remote.sh" "$work/one" "http://127.0.0.1:$dead_port/isos/native/v1"
check 'persistent-reset origin aborted exactly 2 full GETs' \
    test "$(grep -c '^reset GET ' "$work/dead.log")" -eq 2
check 'persistent reset failure reports the failed full GET' \
    grep -q 'full GET failed' "$work/rejected.log"

python3 "$root/test/lib/range-http-server.py" "$stall_port" "$dest" --stall-first-gets 1 \
    >"$work/stall.log" 2>&1 & stall_pid=$!
for _ in {1..30}; do
    curl -fsS --max-time 2 "http://127.0.0.1:$stall_port/" -o /dev/null 2>/dev/null && break
    sleep 0.1
done
check 'stall origin started' kill -0 "$stall_pid"
check 'stalled full GET is aborted and retried' \
    timeout 25 env PUBLISH_HTTP_GET_SPEED_TIME=2 PUBLISH_HTTP_GET_SPEED_LIMIT=1000 PUBLISH_HTTP_GET_RETRIES=3 \
    "$publish/verify-remote.sh" "$work/one" "http://127.0.0.1:$stall_port/isos/native/v1"
check 'stall origin stalled exactly 1 full GET' \
    test "$(grep -c '^stall GET ' "$work/stall.log")" -eq 1

timeout 120 "$publish/promote.sh" --keep-candidate "${signing[@]}" "$work/one" "$base" "$dest" \
    >"$work/promoted.log"
index_dir="$dest/isos/native/v1"
check 'first promotion reports no outgoing signed index' \
    grep -q 'No existing signed index to archive' "$work/promoted.log"
check 'signed index validates against ephemeral pubring' \
    gpgv --keyring "$pubring" "$index_dir/SHA256SUMS.gpg" "$index_dir/SHA256SUMS"
check 'both index objects carry no-store cache policy' \
    bash -c 'grep -q no-store "$1/SHA256SUMS.gpg.meta.json" && grep -q no-store "$1/SHA256SUMS.meta.json"' _ "$index_dir"
check 'final ISO keeps immutable cache policy without installer facts' \
    jq -e '."Cache-Control" == "public, max-age=31536000, immutable" and length == 1' \
    "$index_dir/$(basename "$iso1").meta.json"
facts=installer-info-data.json
check 'live facts match the staged copy exactly' \
    cmp "$index_dir/$facts" "$index_dir/.candidate/$v1/$facts"
check 'live facts use no-store cache policy' \
    jq -e '."Cache-Control" == "no-store"' "$index_dir/$facts.meta.json"
check 'live facts record the exact ISO and full Debian package version from the build' \
    jq -e --arg v "$v1" --arg name "$(basename "$iso1")" --arg firn "$firn_version" --arg commit "$(git -C "$root" rev-parse HEAD)" \
    '. == {iso_version: $v, iso_name: $name, firn_version: $firn, snosi_commit: $commit}' "$index_dir/$facts"
check 'public origin serves signed first ISO version' \
    timeout 120 "$publish/verify-published-index.sh" --pubring "$pubring" --expect-version "$v1" --attempts 1 --delay 0 "$base"
reject 'public index rejects a version not yet promoted' \
    timeout 120 "$publish/verify-published-index.sh" --pubring "$pubring" --expect-version "$v2" --attempts 1 --delay 0 "$base"
cp "$index_dir/SHA256SUMS.gpg" "$work/sig.bak"
printf tamper >>"$index_dir/SHA256SUMS.gpg"
reject 'public index rejects tampered signature' \
    timeout 120 "$publish/verify-published-index.sh" --pubring "$pubring" --attempts 1 --delay 0 "$base"
cp "$work/sig.bak" "$index_dir/SHA256SUMS.gpg"

"$publish/publish-candidate.sh" "$work/two" "$dest" >/dev/null
check 'second ISO candidate verifies' \
    timeout 120 "$publish/verify-remote.sh" "$work/two" "$base"

cp "$index_dir/SHA256SUMS" "$work/first-sums"
cp "$index_dir/SHA256SUMS.gpg" "$work/first-sig"

# Simulate a corrupt transfer after candidate verification: the final GET
# succeeds and has the right size, but its bytes are not the verified ISO.
candidate2="$index_dir/.candidate/$v2/$(basename "$iso2")"
printf 'X' | dd of="$candidate2" bs=1 seek=0 count=1 conv=notrunc status=none
reject 'promotion refuses to sign corrupt final bytes after candidate verification' \
    timeout 120 "$publish/promote.sh" "${signing[@]}" "$work/two" "$base" "$dest"
check 'promotion reports the final digest mismatch' \
    grep -q 'Error: final object digest mismatch' "$work/rejected.log"
check 'digest mismatch leaves the live manifest unchanged' \
    cmp "$work/first-sums" "$index_dir/SHA256SUMS"
check 'digest mismatch leaves the live signature unchanged' \
    cmp "$work/first-sig" "$index_dir/SHA256SUMS.gpg"
"$publish/publish-candidate.sh" "$work/two" "$dest" >/dev/null

# The shipped import keyring does not trust the fixture signer. A new
# signature from that signer must not replace either member of the live pair.
reject 'promotion rejects a new index signed by an untrusted key' \
    timeout 120 "$publish/promote.sh" --signing-key "$secret" --passphrase-file "$passphrase_file" \
    "$work/two" "$base" "$dest"
check 'promotion stopped at new-index signature verification' \
    grep -q 'Error: new index signature verification failed' "$work/rejected.log"
check 'failed promotion leaves the live manifest unchanged' \
    cmp "$work/first-sums" "$index_dir/SHA256SUMS"
check 'failed promotion leaves the live signature unchanged' \
    cmp "$work/first-sig" "$index_dir/SHA256SUMS.gpg"

# Fail only the optional facts writes (or corrupt their readback). Normal
# local-destination copies, including the ISO and signed index, still run.
cp "$index_dir/$facts" "$work/first-facts"
mkdir "$work/failure-bin"
cat >"$work/failure-bin/cp" <<'SH'
#!/bin/bash
set -euo pipefail
target=${@: -1}
case "$FACTS_FAILURE:$target" in
    candidate:*/.candidate/*/installer-info-data.json.*.tmp | live:"$LIVE_FACTS".*.tmp)
        exit 1
        ;;
    readback:*/readback-installer-info-data.json)
        printf 'corrupt readback' >"$target"
        ;;
    *) exec "$REAL_CP" "$@" ;;
esac
SH
chmod +x "$work/failure-bin/cp"
for failure in candidate readback live; do
    case "$failure" in
        candidate) warning='Installer facts candidate upload failed' ;;
        readback) warning='Installer facts candidate readback failed' ;;
        live) warning='Live installer facts upload failed' ;;
    esac
    if ! env PATH="$work/failure-bin:$PATH" FACTS_FAILURE="$failure" \
        REAL_CP="$(command -v cp)" LIVE_FACTS="$index_dir/$facts" \
        timeout 120 "$publish/promote.sh" --keep-candidate "${signing[@]}" "$work/two" "$base" "$dest" \
        >"$work/$failure.log" 2>&1; then
        cat "$work/$failure.log" >&2
        echo "not ok - $failure facts failure broke promotion" >&2
        exit 1
    fi
    check "$failure facts failure warns without failing promotion" grep -q "^::warning::$warning" "$work/$failure.log"
    check "$failure facts failure does not replace the live facts" cmp "$work/first-facts" "$index_dir/$facts"
    check "signed index serves the second ISO despite $failure facts failure" \
        timeout 120 "$publish/verify-published-index.sh" --pubring "$pubring" --expect-version "$v2" --attempts 1 --delay 0 "$base"
done

# Exercise the rclone branch with a file-backed stub. Only optional R2
# operations get short fixture deadlines; exercise the real timeout binary
# and an rclone process that does not exit on SIGTERM.
mkdir "$work/rclone-bin"
cat >"$work/rclone-bin/timeout" <<'SH'
#!/bin/bash
set -euo pipefail
[[ $# -ge 5 && $1 == --verbose && $2 == --kill-after=5s && $3 == 20s && $4 == rclone ]]
export BOUNDED_RCLONE=yes
exec "$REAL_TIMEOUT" --verbose --kill-after=0.2s 1s "${@:4}"
SH
cat >"$work/rclone-bin/rclone" <<'SH'
#!/bin/bash
set -euo pipefail
local_path() {
    local path=$1
    if [[ $path == fixture:* ]]; then path="$RCLONE_ROOT/${path#fixture:}"; fi
    printf '%s\n' "$path"
}
record() { printf '%s%s\n' "$1" "${BOUNDED_RCLONE:+ (bounded)}" >>"$EVENTS"; }
bad_args() {
    record "unexpected rclone arguments: $*"
    exit 2
}
case "$1" in
    lsf)
        [[ $# -eq 2 ]] || bad_args "$@"
        source_path=$(local_path "$2")
        if [[ -f $source_path ]]; then basename "$source_path"; fi
        ;;
    copyto)
        event=""
        expected=()
        case "$2:$3" in
            *:fixture:*/.candidate/*/installer-info-data.json) event=candidate ;;
            fixture:*/.candidate/*/installer-info-data.json:*) event=readback ;;
            *:fixture:*/installer-info-data.json) event=live ;;
            *:fixture:/isos/native/v1/SHA256SUMS.gpg) event=signature ;;
            *:fixture:/isos/native/v1/SHA256SUMS) event=index ;;
            *:fixture:*.iso) expected=(--header-upload 'Cache-Control: public, max-age=31536000, immutable') ;;
        esac
        case "$event" in
            candidate | live) expected=(--header-upload 'Cache-Control: no-store' --s3-no-head) ;;
            signature | index) expected=(--header-upload 'Cache-Control: no-store') ;;
        esac
        [[ $# -eq $((3 + ${#expected[@]})) ]] || bad_args "$@"
        for i in "${!expected[@]}"; do
            arg=$((4 + i))
            [[ ${!arg} == "${expected[i]}" ]] || bad_args "$@"
        done
        [[ -z $event ]] || record "$event"
        if [[ $event == live && $STALL_LIVE == yes ]]; then
            trap '' TERM
            exec sleep 30
        fi
        target=$(local_path "$3")
        mkdir -p "$(dirname "$target")"
        cp "$(local_path "$2")" "$target"
        ;;
    purge)
        [[ $# -eq 2 ]] || bad_args "$@"
        record cleanup
        rm -rf "$(local_path "$2")"
        ;;
    *) exit 2 ;;
esac
SH
cat >"$work/rclone-bin/cdn-purge" <<'SH'
#!/bin/bash
set -euo pipefail
printf 'cdn purge\n' >>"$EVENTS"
SH
chmod +x "$work/rclone-bin/"*

rclone_promote() {
    "$(command -v timeout)" --kill-after=2s 15s env \
        PATH="$work/rclone-bin:$PATH" REAL_TIMEOUT="$(command -v timeout)" \
        RCLONE_ROOT="$dest" EVENTS="$work/order" STALL_LIVE="$1" \
        "$publish/promote.sh" --purge-hook cdn-purge "${signing[@]}" "$work/two" "$base" 'rclone:fixture:'
}
printf '%s\n' signature index 'cdn purge' 'candidate (bounded)' 'readback (bounded)' \
    'cleanup (bounded)' 'live (bounded)' >"$work/expected-order"
if ! rclone_promote yes >"$work/expiry.log" 2>&1; then
    cat "$work/expiry.log" >&2
    echo 'not ok - stalled rclone broke promotion' >&2
    exit 1
fi
check 'facts use bounded rclone calls after the CDN purge, with the live write last' \
    diff -u "$work/expected-order" "$work/order"
check 'timeout kills the stalled live upload even when it ignores SIGTERM' \
    grep -q 'sending signal KILL to command.*rclone' "$work/expiry.log"
check 'live facts timeout warns without failing promotion' \
    grep -q '^::warning::Live installer facts upload failed' "$work/expiry.log"
check 'live facts timeout preserves the previous live facts' cmp "$work/first-facts" "$index_dir/$facts"

: >"$work/order"
PATH="$work/rclone-bin:$PATH" RCLONE_ROOT="$dest" EVENTS="$work/order" \
    "$publish/publish-candidate.sh" "$work/two" 'rclone:fixture:' >/dev/null
rclone_promote no >"$work/rclone-promoted.log" 2>&1
check 'successful rclone promotion ends with the live facts write' diff -u "$work/expected-order" "$work/order"
check 'successful upload publishes live facts for the second ISO' \
    jq -e --arg name "$(basename "$iso2")" '.iso_name == $name' "$index_dir/$facts"
check 'second promotion archives the outgoing signed ISO index' \
    test -f "$index_dir/.history/$v1/SHA256SUMS.gpg"
check 'public index serves second ISO version' \
    timeout 120 "$publish/verify-published-index.sh" --pubring "$pubring" --expect-version "$v2" --attempts 1 --delay 0 "$base"
reject 'missing pubring prevents promotion' \
    timeout 120 "$publish/promote.sh" --signing-key "$secret" --passphrase-file "$passphrase_file" \
    --pubring "$work/missing.gpg" "$work/one" "$base" "$dest"

echo "ISO publication pipeline: $pass checks passed"
