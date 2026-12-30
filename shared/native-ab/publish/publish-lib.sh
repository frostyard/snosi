#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Shared helpers for installer ISO publication. Source this library; do not
# execute it directly.
#
# DEST is the publication origin root. A local path is used for rehearsal
# (created if missing); rclone:<remote>:<bucket>[/prefix] selects a remote.
# Only the literal rclone: prefix selects the remote backend.
# prepare-iso-publication.sh records the path below DEST (isos/native/v1).
#
# Local-rehearsal Cache-Control intent: a plain `python3 -m http.server`
# origin cannot be told to emit custom response headers, so local writes
# additionally produce a "<name>.meta.json" sidecar recording the intended
# header (e.g. {"Cache-Control": "public, max-age=31536000, immutable"}).
# Real-remote uploads set the header directly via rclone's
# --header-upload flag; no sidecar is written for the rclone path.
set -euo pipefail

# ---------------------------------------------------------------------------
# Atomic local writes: write a temp file next to the destination and rename it
# into place only once fully written. Remove pending temp files on exit.
# ---------------------------------------------------------------------------

declare -a _PUBLISH_LIB_PENDING_TMPFILES=()
declare -a _PUBLISH_LIB_EXTRA_CLEANUP=()

_publish_lib_cleanup() {
    local f cmd
    for f in "${_PUBLISH_LIB_PENDING_TMPFILES[@]+"${_PUBLISH_LIB_PENDING_TMPFILES[@]}"}"; do
        [[ -n "$f" && -e "$f" ]] && rm -f "$f"
    done
    for cmd in "${_PUBLISH_LIB_EXTRA_CLEANUP[@]+"${_PUBLISH_LIB_EXTRA_CLEANUP[@]}"}"; do
        eval "$cmd" || true
    done
}
trap _publish_lib_cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# register_cleanup cmd -- run `cmd` (via eval) during the shared EXIT trap,
# in addition to pending temp-file removal. Used e.g. to remove an ephemeral
# GNUPGHOME.
register_cleanup() { # cmd
    _PUBLISH_LIB_EXTRA_CLEANUP+=("$1")
}

# new_tmpfile dst -- creates+registers a temp file next to dst, result in
# $NEW_TMPFILE. Do not invoke via command substitution: the subshell would
# swallow the array append.
new_tmpfile() { # dst
    local dst="$1"
    mkdir -p "$(dirname "$dst")"
    NEW_TMPFILE="$(mktemp --suffix=.tmp "${dst}.XXXXXX")"
    _PUBLISH_LIB_PENDING_TMPFILES+=("$NEW_TMPFILE")
}

# commit_tmpfile tmp dst -- rename tmp into place and stop tracking it.
commit_tmpfile() { # tmp dst
    local tmp="$1" dst="$2" i
    mv -f "$tmp" "$dst"
    for i in "${!_PUBLISH_LIB_PENDING_TMPFILES[@]}"; do
        [[ "${_PUBLISH_LIB_PENDING_TMPFILES[$i]}" == "$tmp" ]] && unset '_PUBLISH_LIB_PENDING_TMPFILES[i]'
    done
}

# ---------------------------------------------------------------------------
# DEST parsing
# ---------------------------------------------------------------------------

# dest_parse dest -- sets DEST_KIND (local|rclone) and either
# DEST_LOCAL_ROOT (local) or DEST_RCLONE_TARGET (rclone, the raw
# "<remote>:<path>" string to hand to rclone).
dest_parse() { # dest
    local dest="$1"
    if [[ "$dest" == rclone:* ]]; then
        DEST_KIND=rclone
        DEST_RCLONE_TARGET="${dest#rclone:}"
        [[ -n "$DEST_RCLONE_TARGET" ]] || { echo "Error: empty rclone target in DEST '$dest'" >&2; exit 1; }
        command -v rclone >/dev/null || { echo "Error: DEST requests rclone but rclone is not installed" >&2; exit 1; }
    else
        DEST_KIND=local
        mkdir -p "$dest"
        DEST_LOCAL_ROOT="$(cd "$dest" && pwd)"
    fi
}

# candidate_subpath version -- relative to the ISO publication path, where
# publish-candidate.sh stages objects (this repo's own convention; not part
# of the frozen public names, never a final name).
candidate_subpath() { # version
    echo ".candidate/$1"
}

# history_subpath version -- where promote.sh archives the outgoing signed
# index pair, relative to the ISO publication path.
history_subpath() { # version
    echo ".history/$1"
}

# ---------------------------------------------------------------------------
# Writes: dest_put_file local-src relpath [cache-control [key=value ...]]
# Copies local-src to DEST/relpath. For local DEST: atomic copy + optional
# ".meta.json" sidecar with the intended headers and custom metadata.
# For rclone DEST: rclone copyto with --header-upload for Cache-Control.
# ---------------------------------------------------------------------------

dest_put_file() { # local-src relpath [cache-control [key=value ...]]
    local src="$1" relpath="$2" cache_control="${3:-}"
    local -a metadata=("${@:4}")
    case "$DEST_KIND" in
    local)
        local dst="$DEST_LOCAL_ROOT/$relpath" tmp
        new_tmpfile "$dst"
        tmp="$NEW_TMPFILE"
        cp --sparse=always "$src" "$tmp"
        commit_tmpfile "$tmp" "$dst"
        if [[ -n "$cache_control" ]]; then
            local meta_dst="${dst}.meta.json"
            new_tmpfile "$meta_dst"
            tmp="$NEW_TMPFILE"
            jq -n --arg cache_control "$cache_control" '
                ($ARGS.positional | map(capture("^(?<key>[^=]+)=(?<value>.*)$")) | from_entries)
                + {"Cache-Control": $cache_control}
            ' --args "${metadata[@]}" >"$tmp"
            commit_tmpfile "$tmp" "$meta_dst"
        fi
        ;;
    rclone)
        local -a args=(copyto "$src" "$DEST_RCLONE_TARGET/$relpath")
        [[ -z "$cache_control" ]] || args+=(--header-upload "Cache-Control: $cache_control")
        rclone "${args[@]}"
        ;;
    *)
        echo "Error: dest_put_file called before dest_parse" >&2
        exit 1
        ;;
    esac
}

# dest_copy_object src-relpath dst-relpath [cache-control [key=value ...]]
# Copies an object already at DEST/src-relpath to DEST/dst-relpath. Explicit
# custom metadata uses a streaming transfer; otherwise prefer server-side copy.
dest_copy_object() { # src-relpath dst-relpath [cache-control [key=value ...]]
    local src_rel="$1" dst_rel="$2" cache_control="${3:-}"
    local -a metadata=("${@:4}")
    case "$DEST_KIND" in
    local)
        [[ -f "$DEST_LOCAL_ROOT/$src_rel" ]] || {
            echo "Error: candidate object missing, cannot promote: $DEST_LOCAL_ROOT/$src_rel" >&2
            exit 1
        }
        dest_put_file "$DEST_LOCAL_ROOT/$src_rel" "$dst_rel" "$cache_control" "${metadata[@]}"
        ;;
    rclone)
        # rclone copyto of a MISSING source exits 0 on bucket backends
        # (empty-prefix semantics, same as dest_object_exists above) --
        # a silent no-op copy. Mirror the local branch's explicit
        # source-exists refusal instead.
        dest_object_exists "$src_rel" || {
            echo "Error: source object missing, cannot copy: $DEST_RCLONE_TARGET/$src_rel" >&2
            exit 1
        }
        local -a args=(copyto "$DEST_RCLONE_TARGET/$src_rel" "$DEST_RCLONE_TARGET/$dst_rel")
        if (( ${#metadata[@]} )); then
            # Ubuntu's rclone 1.60 does not apply --metadata-set on S3
            # server-side copies. Stream to the final object with explicit
            # metadata and don't skip it on a retry with identical bytes.
            args+=(--disable Copy --ignore-times --metadata --metadata-set "cache-control=$cache_control")
            local entry
            for entry in "${metadata[@]}"; do args+=(--metadata-set "$entry"); done
        else
            [[ -z "$cache_control" ]] || args+=(--header-upload "Cache-Control: $cache_control")
        fi
        rclone "${args[@]}"
        ;;
    esac
}

# dest_read_object relpath outfile -- fetch DEST/relpath's bytes into
# outfile, directly from the storage backend without going through HTTP.
# Fails (and leaves no outfile) when the object is missing, on every
# backend: `rclone cat`/`copyto` of a nonexistent object exit 0 on bucket
# backends (see dest_object_exists below), so success is judged by the
# copy actually producing outfile, not by rclone's exit status.
dest_read_object() { # relpath outfile
    local relpath="$1" outfile="$2"
    case "$DEST_KIND" in
    local)
        [[ -f "$DEST_LOCAL_ROOT/$relpath" ]] || return 1
        cp "$DEST_LOCAL_ROOT/$relpath" "$outfile"
        ;;
    rclone)
        rm -f "$outfile"
        rclone copyto "$DEST_RCLONE_TARGET/$relpath" "$outfile" || return 1
        [[ -f "$outfile" ]]
        ;;
    esac
}

# dest_object_exists relpath -- true iff an object exists at DEST/relpath.
# rclone's exit code is BACKEND-DEPENDENT for a missing object: directory
# backends (local) exit 3, but bucket backends (S3/R2) have no real
# directories, so `rclone lsf` of a nonexistent object is just an empty
# prefix listing -- exit 0, empty output. Trusting the exit code alone made
# this return true for missing objects on R2 (promote.sh's archive block
# took the wrong branch on a first promotion, observed live 2026-07-16), so
# existence is judged by lsf actually printing the object's name.
dest_object_exists() { # relpath
    local relpath="$1"
    case "$DEST_KIND" in
    local)
        [[ -f "$DEST_LOCAL_ROOT/$relpath" ]]
        ;;
    rclone)
        [[ "$(rclone lsf "$DEST_RCLONE_TARGET/$relpath" 2>/dev/null)" == "$(basename "$relpath")" ]]
        ;;
    esac
}

# ---------------------------------------------------------------------------
# HTTP verification helpers (verify-remote.sh, promote.sh)
# ---------------------------------------------------------------------------

# Retry budget for the whole-object HEAD/GET helpers below. Three of the
# last 60 build-installer-iso.yml runs failed with "curl: (56) Recv failure:
# Connection reset by peer" in the middle of a full GET of the published ISO
# candidate (twice in test/native-iso-boot-smoke-test.sh's download, once in
# verify-remote.sh's http_get_to_file). A reset after the response headers is
# a transient edge/origin fault, not a verdict about the object. Plain
# `curl --retry N` does NOT retry curl errors 56 (recv failure) or 18
# (partial file), so the retry needs --retry-all-errors; without it the
# retry budget is dead weight for exactly the failure that was observed.
# No --retry-delay is set on purpose: curl then backs off exponentially
# (1, 2, 4, 8, 16 s), and --retry-max-time bounds the whole retry window.
# The check still fails closed: after the last attempt the helper returns
# curl's non-zero status and the caller reports the failure as before.
# PUBLISH_HTTP_GET_RETRIES is curl's retry count, so 0 means one attempt.
# #1218: a slow full GET could run to --max-time 600 and never start a retry.
# Full GETs abort below this env-overridable byte-rate floor after the set time,
# so curl can start a retry while --retry-max-time still leaves room.
PUBLISH_HTTP_GET_RETRIES="${PUBLISH_HTTP_GET_RETRIES:-5}"
PUBLISH_HTTP_GET_RETRY_MAX_TIME="${PUBLISH_HTTP_GET_RETRY_MAX_TIME:-300}"
PUBLISH_HTTP_GET_SPEED_LIMIT="${PUBLISH_HTTP_GET_SPEED_LIMIT:-1048576}"
PUBLISH_HTTP_GET_SPEED_TIME="${PUBLISH_HTTP_GET_SPEED_TIME:-60}"

# http_size url -- prints Content-Length via a HEAD request. A retried HEAD
# can print its headers more than once, so only the LAST content-length
# value is reported; none at all (curl failed on every attempt) exits 1.
http_size() { # url
    curl -fsSL --connect-timeout 10 --max-time 30 \
        --retry "$PUBLISH_HTTP_GET_RETRIES" --retry-all-errors \
        --retry-max-time "$PUBLISH_HTTP_GET_RETRY_MAX_TIME" -I "$1" |
        tr -d '\r' |
        awk -F': ' 'tolower($1) == "content-length" {value=$2} END {if (value == "") exit 1; print value}'
}

# http_get_sha256 url -- downloads the full body and prints its sha256sum
# (the download itself is discarded; callers that also need the bytes
# should call http_get_to_file instead). A failed transfer returns 1 here
# instead of hashing the partial file: the bytes on disk are only the
# reference for the checks below when curl reports a complete body.
http_get_sha256() { # url
    local tmp
    tmp="$(mktemp /var/tmp/publish-lib-http.XXXXXX)"
    register_cleanup "rm -f '$tmp'"
    curl -fsSL --connect-timeout 10 --max-time 600 \
        --speed-limit "$PUBLISH_HTTP_GET_SPEED_LIMIT" --speed-time "$PUBLISH_HTTP_GET_SPEED_TIME" \
        --retry "$PUBLISH_HTTP_GET_RETRIES" --retry-all-errors \
        --retry-max-time "$PUBLISH_HTTP_GET_RETRY_MAX_TIME" "$1" -o "$tmp" || return 1
    sha256sum "$tmp" | cut -d' ' -f1
}

# http_get_to_file url outfile -- full GET, saved to outfile.
http_get_to_file() { # url outfile
    curl -fsSL --connect-timeout 10 --max-time 600 \
        --speed-limit "$PUBLISH_HTTP_GET_SPEED_LIMIT" --speed-time "$PUBLISH_HTTP_GET_SPEED_TIME" \
        --retry "$PUBLISH_HTTP_GET_RETRIES" --retry-all-errors \
        --retry-max-time "$PUBLISH_HTTP_GET_RETRY_MAX_TIME" "$1" -o "$2"
}

# Retry budget for the range GETs below. A cold (uncached) object on the
# public origin is served by Cloudflare with cf-cache-status BYPASS/DYNAMIC,
# and in that state the edge answers the FIRST Range request with a full
# HTTP 200 body -- the very "origin ignores Range" shape this check exists to
# catch -- while every subsequent request for the same object correctly
# returns 206. Reproduced 2026-08-29 against a promoted 749 MiB installer ISO:
# attempt 1 HTTP 200 (curl rc=63, --max-filesize tripped), attempts 2-4 HTTP
# 206 with the exact Content-Range. One attempt therefore cannot distinguish
# "this origin is broken" from "this object had not been fetched through the
# edge yet", and the single-shot check failed a genuine publication
# (build-installer-iso.yml run 33199899342).
#
# Retrying is not a weakening of the contract: the check still fails closed,
# with the identical diagnostic, when the origin ignores Range on EVERY
# attempt. Only a transient first-fetch artifact is absorbed.
PUBLISH_HTTP_RANGE_ATTEMPTS="${PUBLISH_HTTP_RANGE_ATTEMPTS:-4}"
PUBLISH_HTTP_RANGE_RETRY_DELAY="${PUBLISH_HTTP_RANGE_RETRY_DELAY:-2}"

# _http_range_sha256_once url start end -- one range GET attempt. Prints the
# sha256 of the returned bytes on success. Returns 0 on success, 2 when the
# failure is transient (worth another attempt), 1 when it is permanent.
# Diagnostics go to stderr in both failure cases so the final attempt's
# message is what the caller reports.
_http_range_sha256_once() { # url start end
    local url="$1" start="$2" end="$3"
    local tmp headers curl_rc=0 http_code content_length content_range actual_size
    local expected_size=$(( end - start + 1 ))
    tmp="$(mktemp /var/tmp/publish-lib-http.XXXXXX)"
    register_cleanup "rm -f '$tmp'"
    headers="$(mktemp /var/tmp/publish-lib-http-headers.XXXXXX)"
    register_cleanup "rm -f '$headers'"

    curl -fsSL --connect-timeout 10 --max-time 60 \
        --max-filesize "$expected_size" -r "$start-$end" \
        -D "$headers" "$url" -o "$tmp" || curl_rc=$?

    http_code="$(tr -d '\r' <"$headers" |
        awk '/^HTTP\// {code=$2} END {print code}')"
    content_length="$(tr -d '\r' <"$headers" |
        awk '/^HTTP\// {value=""} tolower($1) == "content-length:" {value=$2} END {print value}')"
    content_range="$(tr -d '\r' <"$headers" |
        awk '/^HTTP\// {value=""} tolower($1) == "content-range:" {$1=""; sub(/^ /, ""); value=$0} END {print value}')"
    actual_size="$(stat -c %s "$tmp" 2>/dev/null || echo 0)"

    if [[ "$http_code" == "200" ]]; then
        echo "http_range_sha256: server ignored Range $start-$end: HTTP 200, Content-Length ${content_length:-unknown}" >&2
        return 2
    fi
    if [[ "$curl_rc" -ne 0 ]]; then
        echo "http_range_sha256: range GET $start-$end failed: curl rc=$curl_rc, HTTP ${http_code:-unknown}" >&2
        return 2
    fi
    if [[ "$http_code" != "206" ]]; then
        echo "http_range_sha256: range GET $start-$end returned HTTP ${http_code:-unknown}, expected 206" >&2
        # 5xx and 429 are the origin/edge being unwell, not a Range-capability
        # verdict; every other non-206 is a deterministic answer.
        if [[ "$http_code" =~ ^(5[0-9][0-9]|429)$ ]]; then
            return 2
        fi
        return 1
    fi
    if [[ "$content_range" != "bytes $start-$end/"* ]]; then
        echo "http_range_sha256: range GET $start-$end returned invalid Content-Range '${content_range:-missing}'" >&2
        return 1
    fi
    if [[ "$actual_size" -ne "$expected_size" ]]; then
        # A 206 that is short is a truncated transfer, not a Range verdict.
        echo "http_range_sha256: range GET $start-$end returned $actual_size byte(s), expected $expected_size" >&2
        return 2
    fi

    sha256sum "$tmp" | cut -d' ' -f1
}

# http_range_sha256 url start end -- GETs byte range [start,end] (inclusive,
# HTTP Range semantics) and prints its sha256sum. Requires HTTP 206, the exact
# Content-Range, and the requested byte count. The transfer is capped at that
# count so an origin that ignores Range cannot download the full object.
#
# Transient failures (see PUBLISH_HTTP_RANGE_ATTEMPTS above) are retried; a
# permanent one aborts immediately. Either way an unsuccessful call returns 1
# after emitting the last attempt's diagnostic, so callers keep failing closed.
http_range_sha256() { # url start end
    local url="$1" start="$2" end="$3"
    local attempt=1 rc=0 result delay="$PUBLISH_HTTP_RANGE_RETRY_DELAY"

    while :; do
        rc=0
        result="$(_http_range_sha256_once "$url" "$start" "$end")" || rc=$?
        if [[ "$rc" -eq 0 ]]; then
            [[ "$attempt" -eq 1 ]] || echo "http_range_sha256: range GET $start-$end succeeded on attempt $attempt" >&2
            printf '%s\n' "$result"
            return 0
        fi
        if [[ "$rc" -ne 2 || "$attempt" -ge "$PUBLISH_HTTP_RANGE_ATTEMPTS" ]]; then
            return 1
        fi
        echo "http_range_sha256: retrying range GET $start-$end in ${delay}s (attempt $attempt/$PUBLISH_HTTP_RANGE_ATTEMPTS)" >&2
        [[ "$delay" -le 0 ]] || sleep "$delay"
        delay=$(( delay * 2 ))
        attempt=$(( attempt + 1 ))
    done
}

# local_range_sha256 file start end -- sha256 of the same inclusive byte
# range read directly from a local file, for comparison against
# http_range_sha256's result.
local_range_sha256() { # file start end
    local file="$1" start="$2" end="$3"
    local count=$(( end - start + 1 ))
    dd if="$file" bs=1 skip="$start" count="$count" status=none | sha256sum | cut -d' ' -f1
}

# ---------------------------------------------------------------------------
# publication-info.json / SHA256SUMS readers (prepared-dir consumers)
# ---------------------------------------------------------------------------

# read_publication_info prepared-dir -- sets PUB_PRODUCT, PUB_CHANNEL,
# PUB_VERSION, PUB_DEST_PATH from prepared-dir/publication-info.json, for use
# by the sourcing script (not read within this library itself, hence the
# disable directive immediately below).
#
# PUB_DEST_PATH is the path below DEST, set by prepare-iso-publication.sh.
# shellcheck disable=SC2034
read_publication_info() { # prepared-dir
    local info="$1/publication-info.json"
    [[ -f "$info" ]] || { echo "Error: publication-info.json not found in $1 (run prepare-iso-publication.sh first)" >&2; exit 1; }
    PUB_PRODUCT="$(jq -er '.product' "$info")"
    PUB_CHANNEL="$(jq -er '.channel' "$info")"
    PUB_VERSION="$(jq -er '.version' "$info")"
    PUB_DEST_PATH="$(jq -er '.dest_path' "$info")"
}

# candidate_object_names prepared-dir -- one filename per line, read from
# prepared-dir/SHA256SUMS (the versioned ISO payload).
candidate_object_names() { # prepared-dir
    local sums="$1/SHA256SUMS"
    [[ -f "$sums" ]] || { echo "Error: SHA256SUMS not found in $1" >&2; exit 1; }
    awk '{print $2}' "$sums"
}

# candidate_object_sha256 prepared-dir name -- expected sha256 for `name`
# per the LOCAL (unsigned, pre-upload) SHA256SUMS. Used only to verify
# uploaded bytes match what was produced locally (verify-remote.sh); never
# used as the source of truth for the final signed index (promote.sh
# regenerates that from re-downloaded bytes, per docs/native-ab-
# contracts.md's "never trust local files" step).
candidate_object_sha256() { # prepared-dir name
    awk -v n="$2" '$2 == n {print $1}' "$1/SHA256SUMS"
}

# ---------------------------------------------------------------------------
# Listing and deletion (retention.sh)
# ---------------------------------------------------------------------------

# dest_list_objects prefix -- one line per object under DEST/prefix
# (recursive), tab-separated: "<mtime epoch seconds>\t<size bytes>\t<relpath>"
# where relpath is relative to DEST root (i.e. it starts with prefix). Only
# objects (never directory markers); local ".meta.json" sidecars are listed
# too and simply ride along with whatever decision their object gets.
# Prints nothing (exit 0) when the prefix holds no objects, on every backend
# (bucket backends have no real directories, see dest_object_exists).
dest_list_objects() { # prefix
    local prefix="${1%/}"
    case "$DEST_KIND" in
    local)
        [[ -d "$DEST_LOCAL_ROOT/$prefix" ]] || return 0
        find "$DEST_LOCAL_ROOT/$prefix" -type f -printf '%T@\t%s\t%P\n' |
            awk -F'\t' -v p="$prefix" 'BEGIN{OFS="\t"} {sub(/\..*$/, "", $1); print $1, $2, p "/" $3}'
        ;;
    rclone)
        # lsf prints the modtime as RFC3339 in the local zone; convert to
        # epoch with date(1) so the caller compares plain integers.
        # --use-server-modtime: the time R2 stored the object, not the
        # uploader's file mtime, and no per-object HEAD request.
        rclone lsf -R --files-only --use-server-modtime --format tsp --separator $'\t' "$DEST_RCLONE_TARGET/$prefix" 2>/dev/null |
            while IFS=$'\t' read -r t s p; do
                printf '%s\t%s\t%s\n' "$(date -d "$t" +%s)" "$s" "$prefix/$p"
            done
        ;;
    *)
        echo "Error: dest_list_objects called before dest_parse" >&2
        exit 1
        ;;
    esac
}

# retention_check_relpath relpath -- true iff relpath is a plain relative key:
# no leading slash, and no empty, "." or ".." segment. A bucket key is
# arbitrary text; a deleter must not act on one that is not a plain path.
retention_check_relpath() { # relpath
    local rel="$1" seg
    [[ -n "$rel" && "$rel" != /* && "$rel" != */ && "$rel" != *$'\n'* ]] || return 1
    local IFS=/
    for seg in $rel; do
        [[ -n "$seg" && "$seg" != . && "$seg" != .. ]] || return 1
    done
}

# dest_delete_listed listfile -- delete every object named in listfile (one
# DEST-relative relpath per line). Local: rm each file plus its ".meta.json"
# sidecar if present. rclone: a single `rclone delete --files-from` batch
# (no --rmdirs; bucket backends have no directories to remove). Fails (non-
# zero) if the backend reports any error, so the caller never reports a
# partial run as clean.
dest_delete_listed() { # listfile
    local listfile="$1" rel
    [[ -s "$listfile" ]] || return 0
    case "$DEST_KIND" in
    local)
        while IFS= read -r rel; do
            [[ -n "$rel" ]] || continue
            rm -f "${DEST_LOCAL_ROOT:?}/$rel" "${DEST_LOCAL_ROOT:?}/$rel.meta.json"
            # Bucket backends have no directories; mirror that by dropping
            # directories the deletion emptied (never the DEST root itself).
            (cd "$DEST_LOCAL_ROOT" && rmdir -p --ignore-fail-on-non-empty "$(dirname "$rel")" 2>/dev/null) || true
        done <"$listfile"
        ;;
    rclone)
        rclone delete --files-from-raw "$listfile" "$DEST_RCLONE_TARGET"
        ;;
    esac
}
