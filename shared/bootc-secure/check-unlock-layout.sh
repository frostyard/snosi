#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Run the selector and keymap parser with the tools actually in the initrd.
# Used by mkosi's kernel postinstallation script and the UKI artifact test.

check_unlock_layout() (
    local root=$1 table=$2 id label item actual uuid i
    local assets=/usr/lib/snosi/unlock-keyboard units=/usr/lib/systemd/system
    local probe=/run/snosi-unlock-layout-check
    local -a files=(
        "$assets/layouts" "$assets/select" "$units/snosi-unlock-layout.service"
        "$units/systemd-ask-password-console.service.d/60-snosi-unlock-layout.conf"
        "$units/plymouth-start.service.d/60-snosi-unlock-layout.conf"
    )
    cmp "$table" "$root$assets/layouts" || return 1
    for item in "${files[@]}"; do
        if [[ ! -s $root$item ]]; then
            echo "Error: startup keyboard module missing nonempty $item" >&2
            return 1
        fi
    done
    # Neither Debian's Trixie initqueue hook nor its Forky udev-started
    # service may overwrite the kernel map after selection.
    for item in 10-console.rules 90-console.rules; do
        if [[ $(readlink "$root/etc/udev/rules.d/$item") != /dev/null ]]; then
            echo "Error: initramfs console setup rule is not masked: $item" >&2
            return 1
        fi
    done
    for item in "$root"/usr/lib/udev/rules.d/*.rules; do
        grep -Fqs 'console-setup' "$item" || continue
        if [[ $(readlink "$root/etc/udev/rules.d/${item##*/}") != /dev/null ]]; then
            echo "Error: initramfs console setup rule is not masked: ${item##*/}" >&2
            return 1
        fi
    done

    mkdir -p "$root$probe" || return 1
    trap 'rm -rf "$root$probe"' EXIT
    while IFS='|' read -r id label; do
        [[ -n $id && -n $label && -s $root$assets/$id.kmap ]] || return 1
        chroot "$root" /usr/bin/loadkeys -u -b "$assets/$id.kmap" >/dev/null || return 1
        printf '%s\n' "$id" >"$root$probe/hint"
        actual=$(chroot "$root" "$assets/select" --parse "$probe/hint") || return 1
        [[ $actual == "$id" ]] || return 1
        actual=$(chroot "$root" "$assets/select" --describe "$actual") || return 1
        [[ $actual == "Startup keyboard: $label" ]] || return 1
        actual=$(chroot "$root" "$assets/select" --keyboard-config "$id") || return 1
        [[ $actual == "XKBLAYOUT=$id"$'\nXKBMODEL=pc105\nXKBVARIANT=\nXKBOPTIONS=' ]] || return 1
    done <"$table"
    printf 'de\n\000' >"$root$probe/hint"
    if chroot "$root" "$assets/select" --parse "$probe/hint"; then
        echo 'Error: initramfs selector accepted a NUL after a valid ESP hint' >&2
        return 1
    fi

    # A pipe, not a regular file: BusyBox od cannot seek past the EFI
    # attribute header on this input, just as on efivarfs.
    uuid=01234567-89AB-CDEF-0123-456789ABCDEF
    actual=$({
        printf '\007\000\000\000'
        for ((i=0; i<${#uuid}; i++)); do printf '%s\000' "${uuid:i:1}"; done
        printf '\000\000'
    } | chroot "$root" "$assets/select" --esp-device) || return 1
    [[ $actual == /dev/disk/by-partuuid/${uuid,,} ]] || return 1
    echo 'bootc secure initramfs startup keyboard validated'
)

check_unlock_layout_image() (
    local initrd=$1 table=$2 scratch
    scratch=$(mktemp -d) || return 1
    trap 'rm -rf "$scratch"' EXIT
    (cd "$scratch" && lsinitrd --unpack "$initrd") || return 1
    check_unlock_layout "$scratch" "$table"
)
