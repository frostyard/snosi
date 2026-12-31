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
}

# Scope the storage choice to Podman and the local import (including bootc's
# skopeo subprocess). Don't let a remote connection, modules, driver or
# storage override redirect commands to the ordinary store.
transfer_exec() {
    env -u CONTAINER_HOST -u CONTAINER_CONNECTION -u CONTAINERS_CONF_OVERRIDE \
        -u CONTAINERS_CONF_MODULES -u STORAGE_DRIVER -u STORAGE_OPTS \
        CONTAINERS_CONF="$transfer_config/bootc-transfer.conf" \
        CONTAINERS_STORAGE_CONF="$transfer_config/bootc-transfer-storage.conf" "$@"
}

transfer_podman() {
    transfer_exec podman "$@"
}

transfer_error() {
    echo "OS update cache: $*; stopping before download or staging" >&2
    return 1
}

# Only inspect metadata; don't start Podman, mount layers or read layer data.
# 0 = usable, 2 = inconsistent, 1 = cannot safely inspect.
transfer_probe() {
    local graph=$transfer_state/storage index ids id layers=$transfer_state/storage/overlay-layers
    for index in "$layers" "$graph/overlay"; do
        if [[ -L $index || ( -e $index && ( ! -d $index || ! -x $index ) ) ]]; then
            return 1
        fi
    done
    for index in "$layers"/{layers,volatile-layers}.json; do
        [[ ! -L $index ]] || return 1
        [[ -e $index ]] || continue
        [[ -f $index ]] || return 1
        # An absent/empty layer index is valid in a just-created store.
        [[ -s $index ]] || continue
        ids=$(jq -rs '
            if length == 1 and (.[0] | type) == "array" and
                all(.[0][]; .id | type == "string" and test("^[0-9a-f]{64}$"))
            then .[0][].id else error("invalid overlay layer index") end
        ' "$index") || return 1
        while IFS= read -r id; do
            [[ -n $id ]] || continue
            [[ ! -L $graph/overlay/$id ]] || return 1
            if [[ ! -d $graph/overlay/$id ]]; then
                return 2
            fi
        done <<<"$ids"
    done
}

transfer_prepare() {
    local path rc=0 pending=$transfer_state/reset-pending
    for path in "$transfer_config"/bootc-transfer{,-storage}.conf; do
        [[ -f $path && -r $path ]] || { transfer_error "missing configuration $path"; return 1; }
    done
    if [[ -z ${SNOSI_TRANSFER_TEST_ROOT-} ]]; then
        for path in /var /var/lib /run; do
            [[ -d $path && ! -L $path && -O $path ]] || { transfer_error "unsafe parent $path"; return 1; }
        done
    fi
    # --one-file-system alone misses bind mounts. Check before using the
    # store, including mounts at the roots and nested under either cache.
    if ! awk -v state="$transfer_state" -v run="$transfer_run" '
        $5 == state || index($5, state "/") == 1 ||
        $5 == run   || index($5, run "/") == 1 { exit 1 }
    ' /proc/self/mountinfo; then
        transfer_error 'private storage contains a mount or mount table is unreadable'
        return 1
    fi
    # The cache parents are fixed, private directories on the host's /var
    # and /run. Never follow a symlink at a parent or storage root.
    for path in "$transfer_state" "$transfer_run" \
        "$transfer_state/storage" "$transfer_run/storage" "$transfer_run/tmp"; do
        if [[ -L $path || ( -e $path && ( ! -d $path || ! -O $path ) ) ]]; then
            transfer_error "unsafe directory $path"
            return 1
        fi
    done
    for path in "$transfer_state" "$transfer_run"; do
        if [[ ! -d $path ]]; then
            (umask 077; mkdir -- "$path") || { transfer_error "cannot create $path"; return 1; }
        fi
        if [[ $(stat -c %a -- "$path") != 700 ]]; then
            transfer_error "expected a private directory at $path"
            return 1
        fi
    done
    if [[ -L $pending || ( -e $pending && ! -f $pending ) ]]; then
        transfer_error 'unsafe reset marker'
        return 1
    fi
    if [[ ! -f $pending ]]; then
        transfer_probe || rc=$?
        if (( rc == 1 )); then
            transfer_error 'cannot inspect private storage safely'
            return 1
        fi
    fi
    if (( rc == 2 )) || [[ -f $pending ]]; then
        echo 'OS update cache is inconsistent; discarding the private download store' >&2
        if ! (umask 077; touch -- "$pending") ||
            ! rm -rf --one-file-system -- "$transfer_state/storage" "$transfer_run/storage" "$transfer_run/tmp" ||
            ! rm -- "$pending"; then
            transfer_error 'reset failed'
            return 1
        fi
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
