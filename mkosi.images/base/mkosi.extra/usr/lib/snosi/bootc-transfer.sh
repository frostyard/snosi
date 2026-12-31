#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Shared by the two managed OS download paths. Caller holds update-stage.lock
# from before transfer_prepare until all its Podman and bootc children exit.

# Used by the two sourcing entry points.
# shellcheck disable=SC2034
transfer_paths() {
    transfer_state=/var/lib/snosi-bootc-transfer
    transfer_run=/run/snosi-bootc-transfer
    transfer_config=/usr/lib/snosi/containers
    transfer_legacy=/var/lib/containers/storage
    transfer_lock_dir=/run/snosi
    # ADR-0009: changing the lock and the store together requires both hooks.
    # SNOSI_RUN_DIR alone only redirects the status/sidecar files.
    if [[ -n ${SNOSI_TRANSFER_TEST_ROOT-} ]]; then
        if [[ -z ${SNOSI_RUN_DIR-} || $SNOSI_RUN_DIR == /run/snosi ||
            $SNOSI_TRANSFER_TEST_ROOT != "$SNOSI_RUN_DIR/transfer-fixture" ]]; then
            echo 'OS update cache: test fixture requires a separate SNOSI_RUN_DIR' >&2
            return 1
        fi
        transfer_lock_dir=$SNOSI_RUN_DIR
        transfer_state=$SNOSI_TRANSFER_TEST_ROOT/state
        transfer_run=$SNOSI_TRANSFER_TEST_ROOT/runtime
        transfer_config=$SNOSI_TRANSFER_TEST_ROOT/config
        transfer_legacy=$SNOSI_TRANSFER_TEST_ROOT/legacy
    fi
    transfer_marker=$transfer_state/download-in-progress
    transfer_started=false
    transfer_in_pull=false
}

# Scope the storage choice to Podman and the local import (including bootc's
# skopeo subprocess). Don't let a remote connection or a storage override
# redirect commands to the ordinary store.
transfer_exec() {
    env -u CONTAINER_HOST -u CONTAINER_CONNECTION -u STORAGE_DRIVER -u STORAGE_OPTS \
        CONTAINERS_STORAGE_CONF="$transfer_config/bootc-transfer-storage.conf" "$@"
}

transfer_podman() {
    # Add private libpod state and file locks without replacing containers.conf.
    CONTAINERS_CONF_OVERRIDE="$transfer_config/bootc-transfer.conf" transfer_exec podman "$@"
}

transfer_error() {
    echo "OS update cache: $*; stopping before download or staging" >&2
    return 1
}

# Mountinfo paths are escaped by the kernel. Keep them escaped while sorting
# deepest first (also keep duplicates for stacked mounts at the same path).
transfer_mounts() {
    local table=/proc/self/mountinfo
    if [[ -n ${SNOSI_TRANSFER_TEST_ROOT-} && -f $SNOSI_TRANSFER_TEST_ROOT/mountinfo ]]; then
        table=$SNOSI_TRANSFER_TEST_ROOT/mountinfo
    fi
    awk -v state="$transfer_state" -v run="$transfer_run" '
        $5 == state || $5 == run { exit 1 }
        index($5, state "/") == 1 || index($5, run "/") == 1 { print length($5), $5 }
    ' "$table" | sort -rn
}

transfer_unmount() {
    local mounts encoded path
    mounts=$(transfer_mounts) || { transfer_error 'cannot read mount table or private cache parent is mounted'; return 1; }
    [[ -n $mounts ]] || return 0
    while read -r _ encoded; do
        # Convert mountinfo octal escapes to bash printf's \0NNN form.
        printf -v path '%b' "${encoded//\\/\\0}"
        case $path in
            "$transfer_state/"*|"$transfer_run/"*) ;;
            *) transfer_error 'unexpected private cache mount path'; return 1 ;;
        esac
        umount --no-canonicalize -- "$path" || { transfer_error "could not unmount $path"; return 1; }
    done <<<"$mounts"
    mounts=$(transfer_mounts) && [[ -z $mounts ]] || {
        transfer_error 'private cache still has mounts after cleanup'
        return 1
    }
}

transfer_prepare() {
    local path
    for path in "$transfer_config"/bootc-transfer{,-storage}.conf; do
        [[ -f $path && -r $path ]] || { transfer_error "missing configuration $path"; return 1; }
    done
    if [[ -z ${SNOSI_TRANSFER_TEST_ROOT-} ]]; then
        for path in /var /var/lib /run; do
            [[ -d $path && ! -L $path && -O $path ]] || { transfer_error "unsafe parent $path"; return 1; }
        done
    fi
    # The fixed cache parents must be private real directories. Don't descend
    # into an alias, and detach stale mounts before inspecting their children.
    for path in "$transfer_state" "$transfer_run"; do
        if [[ -L $path || ( -e $path && ( ! -d $path || ! -O $path ) ) ]]; then
            transfer_error "unsafe directory $path"
            return 1
        fi
        if [[ ! -d $path ]]; then
            (umask 077; mkdir -- "$path") || { transfer_error "cannot create $path"; return 1; }
        fi
        if [[ $(stat -c %a -- "$path") != 700 ]]; then
            transfer_error "expected a private directory at $path"
            return 1
        fi
    done
    transfer_unmount || return 1
    for path in "$transfer_state/storage" "$transfer_run/storage" "$transfer_run/tmp"; do
        if [[ -L $path || ( -e $path && ( ! -d $path || ! -O $path ) ) ]]; then
            transfer_error "unsafe directory $path"
            return 1
        fi
    done
    if [[ -L $transfer_marker || ( -e $transfer_marker && ! -f $transfer_marker ) ]]; then
        transfer_error 'unsafe download marker'
        return 1
    fi
}

transfer_reset_if_interrupted() {
    if [[ -f $transfer_marker ]]; then
        echo 'Previous OS image transfer was interrupted; discarding the private download store' >&2
        # Keep the marker during the reset too. Another interruption here
        # must not turn a partially removed cache into a clean one.
        rm -rf --one-file-system -- "$transfer_state/storage" "$transfer_run/storage" "$transfer_run/tmp" || {
            transfer_error 'reset failed'
            return 1
        }
    fi
}

transfer_begin() {
    # Persist the marker and directory entries before pulling, including
    # the first pull on a just-created cache parent.
    if ! (umask 077; touch -- "$transfer_marker") ||
            ! sync -- "$transfer_marker" "$transfer_state" "${transfer_state%/*}"; then
        transfer_error 'cannot persist download marker'
        return 1
    fi
    transfer_started=true
}

# Run the pull in the caller's shell, not a command substitution. Bash
# defers its TERM trap while it waits for this foreground child, so cleanup
# cannot flush the cache while Podman is still writing it.
transfer_pull() {
    local rc=0
    transfer_in_pull=true
    transfer_podman pull --quiet --signature-policy "$1" "$2" >"$transfer_run/pull-id" || rc=$?
    transfer_in_pull=false
    return "$rc"
}

transfer_stop() {
    # Only the managed caller's TERM is a stop request. A child signalled
    # without that request, a different fatal signal, or an interrupted
    # import still leaves a marker. syncfs is writeback, not a store check.
    if [[ $transfer_in_pull == true ]] && (( $1 <= 125 || $1 == 143 )); then
        # A second TERM (e.g. while systemd reaps the Varlink cgroup) must
        # not interrupt writeback. The unit can still escalate to KILL.
        trap '' TERM
        transfer_complete || true
    fi
}

# Read-only fast path for a registry tag that still names a deployed image.
# This authorizes skipping a pull, never staging or unlocking an image.
transfer_remote_digest() {
    local hash
    [[ $1 =~ ^ghcr\.io/frostyard/(snow|snowfield|floe|sundog):(latest|forky)$ ]] || return 1
    hash=$(timeout --kill-after=2s 15s skopeo inspect --raw "docker://$1" | sha256sum) || return 1
    printf 'sha256:%s\n' "${hash%% *}"
}

transfer_complete() {
    [[ $transfer_started == true ]] || return 0
    # sync -f uses syncfs(2). The disk cache and marker share this filesystem;
    # the runtime cache lives on /run and needn't survive a power cut.
    if ! sync -f -- "$transfer_state" || ! rm -- "$transfer_marker" ||
            ! sync -- "$transfer_state"; then
        echo 'OS update cache: could not durably finish the transfer' >&2
        return 1
    fi
    transfer_started=false
}

transfer_pull_failed() {
    if (( $1 < 126 )); then
        # A normal error (for example a network failure) leaves reusable
        # complete layers; don't discard them on the next attempt.
        transfer_complete
    else
        # Shell launch/signal status: leave the durable marker in place,
        # including if a caller reports a concurrently queued rollback.
        transfer_started=false
    fi
}

legacy_podman() {
    env -u CONTAINER_HOST -u CONTAINER_CONNECTION -u CONTAINERS_STORAGE_CONF \
        -u CONTAINERS_CONF -u CONTAINERS_CONF_OVERRIDE -u CONTAINERS_CONF_MODULES \
        -u STORAGE_DRIVER -u STORAGE_OPTS podman --remote=false "$@"
}

transfer_retire_legacy_tag() {
    local ref=$1 store rc=0 marker
    # Never remove an arbitrary spec image (local paths, custom registries,
    # other tags). These are the only tags the distro migrates.
    [[ $ref =~ ^ghcr\.io/frostyard/(snow|snowfield|floe|sundog):(latest|forky)$ ]] || return 0
    marker=$transfer_run/retired-${ref##*/}
    [[ ! -e $marker && ! -L $transfer_legacy && -d $transfer_legacy ]] || return 0
    # Honor the actual system store for this operation, but don't migrate a
    # host-configured alternative location or initialize a missing store.
    if store=$(legacy_podman info --format '{{.Store.GraphRoot}}') && [[ $store == "$transfer_legacy" ]]; then
        legacy_podman image exists "$ref" || rc=$?
        case $rc in
            0)
                # No force and no parent-image pruning. If a container keeps
                # the image alive, remove ONLY the old update tag instead.
                if ! legacy_podman image rm --no-prune "$ref" >&2 &&
                    ! legacy_podman image untag "$ref" "$ref" >&2; then
                    echo "WARNING: could not retire $ref from legacy OS image storage; not repairing that store" >&2
                    return 0
                fi
                ;;
            1) ;; # No such tag.
            *) echo "WARNING: could not check for $ref in legacy OS image storage" >&2; return 0 ;;
        esac
        touch -- "$marker" || true
    else
        echo "WARNING: default OS image storage unavailable or redirected; leaving $ref alone" >&2
    fi
}
