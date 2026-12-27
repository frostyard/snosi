#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fixture coverage for the bootc shim second-stage reconciler.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RECONCILER="$ROOT_DIR/shared/bootc-secure/tree/usr/libexec/snosi-bootc-bootloader-reconcile"
ESP_LIBRARY="$ROOT_DIR/mkosi.images/base/mkosi.extra/usr/lib/snosi/esp.sh"

PASS=0
FAIL=0
WORK=""

pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

cleanup() { [[ -z "$WORK" ]] || rm -rf -- "$WORK"; }
trap cleanup EXIT

write_layout() { # path ESP-path [second-ESP-path]
    local path=$1 esp=$2 second=${3:-}
    # PATH,TYPE,PARTTYPE,PKNAME without NAME or --tree gives a flat list.
    # Put the other disk's ESP first so picking the first ESP is not enough.
    jq -n --arg esp "$esp" --arg second "$second" '
        def esp($path; $disk):
            {path: $path, type: "part", pkname: $disk, parttype: "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"};
        {blockdevices: [
            {path: "/dev/vdb", type: "disk", pkname: null, parttype: null},
            esp("/dev/vdb1"; "vdb"),
            {path: "/dev/vda", type: "disk", pkname: null, parttype: null},
            {path: "/dev/vda1", type: "part", pkname: "vda", parttype: "4f68bce3-e8cd-4db1-96e7-fbcaf984b709"},
            esp($esp; "vda")
        ]} | if $second != "" then .blockdevices += [esp($second; "vda")] else . end' >"$path"
}

setup_fixture() {
    WORK=$(mktemp -d)
    mkdir -p "$WORK/bin" "$WORK/root/usr/lib/snosi/bootc" "$WORK/esp/EFI/BOOT" "$WORK/run" "$WORK/efivars"
    printf 'certificate\n' >"$WORK/root/usr/lib/snosi/mok.crt"
    printf 'good-new\n' >"$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi"
    printf 'good-old\n' >"$WORK/esp/EFI/BOOT/grubx64.efi"
    printf 'shim\n' >"$WORK/esp/EFI/BOOT/BOOTX64.EFI"
    printf 'mokmanager\n' >"$WORK/esp/EFI/BOOT/mmx64.efi"
    # Fixture Secure Boot variable: 4 attribute bytes, then the value. The
    # default is enabled so unrelated tests keep the fail-closed behaviour.
    printf '\x06\x00\x00\x00\x01' >"$WORK/efivars/SecureBoot"
    printf '\x06\x00\x00\x00\x01\x00' >"$WORK/efivars/BootCurrent"
    write_layout "$WORK/layout.json" /dev/vda3

    cat >"$WORK/bin/stat" <<'EOF'
#!/bin/bash
# Answer only the exact efivarfs type query for the fixture efivars directory.
if [[ $# -eq 5 && $1 == -f && $2 == -c && $3 == %T && $4 == -- && $5 == "$SNOSI_TEST_EFIVARS_DIR" ]]; then
    [[ ${SNOSI_TEST_EFIVARS_STAT_FAIL:-0} != 1 ]] || exit 1
    printf '%s\n' "${SNOSI_TEST_EFIVARS_FSTYPE:-efivarfs}"
    exit 0
fi
exec /usr/bin/stat "$@"
EOF
    cat >"$WORK/bin/cryptsetup" <<'EOF'
#!/bin/bash
printf '  device:  /dev/vda1\n'
EOF
    cat >"$WORK/bin/bootctl" <<'EOF'
#!/bin/bash
[[ -n ${SNOSI_TEST_BOOTCTL_PATH+x} ]] || exit 1
printf '%s\n' "$SNOSI_TEST_BOOTCTL_PATH"
EOF
    cat >"$WORK/bin/lsblk" <<'EOF'
#!/bin/bash
cat "$SNOSI_TEST_LAYOUT"
EOF
cat >"$WORK/bin/findmnt" <<'EOF'
#!/bin/bash
if [[ ${2:-} == -T ]]; then
    [[ ${SNOSI_TEST_BOOTCTL_MOUNTED:-1} == 1 ]] || exit 0
    case "${!#}" in
        OPTIONS) printf '%s\n' "${SNOSI_TEST_BOOTCTL_MOUNT_OPTIONS:-rw,relatime}" ;;
        SOURCE) printf '%s\n' "${SNOSI_TEST_BOOTCTL_DEVICE:-/dev/vda3}" ;;
    esac
    exit 0
fi
[[ ${SNOSI_TEST_MOUNTED_ESP:-0} == 1 ]] || exit 0
case "${!#}" in
    TARGET) printf '%s\n' "$SNOSI_TEST_ESP_ROOT" ;;
    TARGET,OPTIONS) printf '%s %s\n' "$SNOSI_TEST_ESP_ROOT" "${SNOSI_TEST_MOUNT_OPTIONS:-rw,relatime}" ;;
esac
EOF
cat >"$WORK/bin/mount" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$SNOSI_TEST_LOG"
rmdir "$4"
ln -s "$SNOSI_TEST_ESP_ROOT" "$4"
EOF
    cat >"$WORK/bin/umount" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$SNOSI_TEST_LOG"
rm -f -- "$1"
EOF
    cat >"$WORK/bin/sbverify" <<'EOF'
#!/bin/bash
[[ $1 == --cert && $2 == "$SNOSI_TEST_CERT" ]] || exit 1
case "$(cat "$3")" in good-*) exit 0 ;; *) exit 1 ;; esac
EOF
cat >"$WORK/bin/sync" <<'EOF'
#!/bin/bash
count=0
[[ ! -f "$SNOSI_TEST_SYNC_COUNT_FILE" ]] || count=$(<"$SNOSI_TEST_SYNC_COUNT_FILE")
count=$((count + 1))
printf '%s' "$count" >"$SNOSI_TEST_SYNC_COUNT_FILE"
printf '%s\n' "$*" >>"$SNOSI_TEST_LOG"
[[ ${SNOSI_TEST_SYNC_FAIL_ON:-0} != "$count" ]]
EOF
    chmod +x "$WORK/bin/"*
}

run_reconciler() {
    PATH="$WORK/bin:$PATH" \
    SNOSI_BOOTC_RECONCILE_SOURCE="$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi" \
    SNOSI_BOOTC_RECONCILE_CERT="$WORK/root/usr/lib/snosi/mok.crt" \
    SNOSI_BOOTC_RECONCILE_RUN_DIR="$WORK/run" \
    SNOSI_BOOTC_RECONCILE_SECUREBOOT_VAR="$WORK/efivars/SecureBoot" \
    SNOSI_TEST_EFIVARS_DIR="$WORK/efivars" \
    SNOSI_ESP_LIBRARY="$ESP_LIBRARY" \
    SNOSI_TEST_LAYOUT="$WORK/layout.json" \
    SNOSI_TEST_CERT="$WORK/root/usr/lib/snosi/mok.crt" \
    SNOSI_TEST_ESP=/dev/vda3 \
    SNOSI_TEST_ESP_ROOT="$WORK/esp" \
    SNOSI_TEST_LOG="$WORK/log" \
    SNOSI_TEST_SYNC_COUNT_FILE="$WORK/sync-count" \
    "$RECONCILER"
}

assert_same() { # description left right
    if cmp -s "$2" "$3"; then pass "$1"; else fail "$1"; fi
}

assert_failure_keeps_stage() { # description
    local before="$WORK/prior-stage"
    cp "$WORK/esp/EFI/BOOT/grubx64.efi" "$before"
    if run_reconciler >/dev/null 2>&1; then
        fail "$1 rejects the invalid state"
    else
        pass "$1 rejects the invalid state"
    fi
    assert_same "$1 keeps the prior second stage" "$before" "$WORK/esp/EFI/BOOT/grubx64.efi"
}

assert_missing_stage_fails() { # description
    local output
    if output=$(SNOSI_TEST_MOUNTED_ESP=1 run_reconciler 2>&1); then
        fail "$1 fails closed without a second stage"
    elif [[ $output == *'installed shim second stage is missing'* ]]; then
        pass "$1 fails closed without a second stage"
    else
        fail "$1 reports the missing second stage"
    fi
}

test_noop() {
    setup_fixture
    cp "$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi" "$WORK/esp/EFI/BOOT/grubx64.efi"
    if SNOSI_TEST_MOUNTED_ESP=1 run_reconciler; then pass "no-op accepts matching signed stage"; else fail "no-op accepts matching signed stage"; fi
    if [[ ! -s "$WORK/log" ]]; then pass "no-op does not mount or sync"; else fail "no-op does not mount or sync"; fi
    cleanup; WORK=""
}

test_valid_update() {
    setup_fixture
    cp "$WORK/esp/EFI/BOOT/BOOTX64.EFI" "$WORK/shim-before"
    cp "$WORK/esp/EFI/BOOT/mmx64.efi" "$WORK/mm-before"
    if SNOSI_TEST_MOUNTED_ESP=1 run_reconciler; then pass "valid signed update succeeds"; else fail "valid signed update succeeds"; fi
    assert_same "valid update installs immutable source" "$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi" "$WORK/esp/EFI/BOOT/grubx64.efi"
    assert_same "valid update preserves shim" "$WORK/shim-before" "$WORK/esp/EFI/BOOT/BOOTX64.EFI"
    assert_same "valid update preserves MokManager" "$WORK/mm-before" "$WORK/esp/EFI/BOOT/mmx64.efi"
    if grep -q -- '-f' "$WORK/log"; then pass "valid update syncs durable writes"; else fail "valid update syncs durable writes"; fi
    cleanup; WORK=""
}

test_existing_read_only_mount() {
    local before output
    setup_fixture
    cp "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/prior-stage"
    if output=$(SNOSI_TEST_MOUNTED_ESP=1 SNOSI_TEST_MOUNT_OPTIONS=ro,relatime run_reconciler 2>&1); then
        fail "existing read-only ESP mount is rejected"
    elif [[ $output == *'already mounted read-only'* ]]; then
        pass "existing read-only ESP mount is rejected clearly"
    else
        fail "existing read-only ESP mount reports a clear reason"
    fi
    assert_same "existing read-only ESP mount keeps the prior second stage" "$WORK/prior-stage" "$WORK/esp/EFI/BOOT/grubx64.efi"
    if [[ ! -s "$WORK/log" ]]; then pass "existing read-only ESP mount does not remount or write"; else fail "existing read-only ESP mount does not remount or write"; fi
    cleanup; WORK=""
}

test_bootctl_mount() {
    setup_fixture
    mkdir -p "$WORK/bootctl-esp/EFI/BOOT"
    printf 'good-bootctl-old\n' >"$WORK/bootctl-esp/EFI/BOOT/grubx64.efi"
    cp "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/fallback-before"
    if SNOSI_TEST_BOOTCTL_PATH="$WORK/bootctl-esp" run_reconciler; then
        pass "bootctl ESP path is reconciled"
    else
        fail "bootctl ESP path is reconciled"
    fi
    assert_same "bootctl ESP receives the replacement" "$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi" "$WORK/bootctl-esp/EFI/BOOT/grubx64.efi"
    assert_same "bootctl ESP selection leaves the fallback ESP unchanged" "$WORK/fallback-before" "$WORK/esp/EFI/BOOT/grubx64.efi"
    cleanup; WORK=""
}

test_invalid_bootctl_paths() {
    setup_fixture
    SNOSI_TEST_BOOTCTL_PATH=relative/esp assert_failure_keeps_stage "non-absolute bootctl ESP path"
    cleanup; WORK=""

    setup_fixture
    SNOSI_TEST_BOOTCTL_PATH="$WORK/missing" assert_failure_keeps_stage "non-existent bootctl ESP path"
    cleanup; WORK=""
}

test_invalid_bootctl_mounts() {
    setup_fixture
    SNOSI_TEST_BOOTCTL_PATH="$WORK/esp" SNOSI_TEST_BOOTCTL_MOUNTED=0 assert_failure_keeps_stage "unmounted bootctl ESP path"
    cleanup; WORK=""

    setup_fixture
    SNOSI_TEST_BOOTCTL_PATH="$WORK/esp" SNOSI_TEST_BOOTCTL_MOUNT_OPTIONS=ro,relatime assert_failure_keeps_stage "read-only bootctl ESP path"
    cleanup; WORK=""
}

test_wrong_source_signer() {
    setup_fixture
    printf 'wrong-signer\n' >"$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi"
    SNOSI_TEST_MOUNTED_ESP=1 assert_failure_keeps_stage "wrong source signer"
    cleanup; WORK=""
}

test_wrong_temporary_copy() {
    setup_fixture
cat >"$WORK/bin/cp" <<'EOF'
#!/bin/bash
if [[ $1 == "$SNOSI_BOOTC_RECONCILE_SOURCE" ]]; then printf 'wrong-temporary\n' >"$2"; else /bin/cp "$@"; fi
EOF
    chmod +x "$WORK/bin/cp"
    SNOSI_TEST_MOUNTED_ESP=1 assert_failure_keeps_stage "wrong temporary destination verification"
    cleanup; WORK=""
}

test_interrupted_write() {
    setup_fixture
cat >"$WORK/bin/cp" <<'EOF'
#!/bin/bash
if [[ $1 == "$SNOSI_BOOTC_RECONCILE_SOURCE" ]]; then printf 'partial\n' >"$2"; exit 1; else /bin/cp "$@"; fi
EOF
    chmod +x "$WORK/bin/cp"
    SNOSI_TEST_MOUNTED_ESP=1 assert_failure_keeps_stage "interrupted write"
    cleanup; WORK=""
}

test_failed_durability_sync() {
    setup_fixture
    SNOSI_TEST_MOUNTED_ESP=1 SNOSI_TEST_SYNC_FAIL_ON=3 assert_failure_keeps_stage "post-replacement sync failure"
    cleanup; WORK=""
}

test_rollback() {
    setup_fixture
    printf 'good-rollback\n' >"$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi"
    printf 'good-newer\n' >"$WORK/esp/EFI/BOOT/grubx64.efi"
    if SNOSI_TEST_MOUNTED_ESP=1 run_reconciler; then pass "rollback-compatible signed replacement succeeds"; else fail "rollback-compatible signed replacement succeeds"; fi
    assert_same "rollback installs the booted deployment stage" "$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi" "$WORK/esp/EFI/BOOT/grubx64.efi"
    cleanup; WORK=""
}

test_missing_or_ambiguous_esp() {
    setup_fixture
    jq '.blockdevices |= map(select(.path != "/dev/vda3"))' "$WORK/layout.json" >"$WORK/missing.json"
    mv "$WORK/missing.json" "$WORK/layout.json"
    SNOSI_TEST_MOUNTED_ESP=1 assert_failure_keeps_stage "missing colocated ESP"
    cleanup; WORK=""

    setup_fixture
    write_layout "$WORK/layout.json" /dev/vda3 /dev/vda4
    SNOSI_TEST_MOUNTED_ESP=1 assert_failure_keeps_stage "ambiguous colocated ESP"
    cleanup; WORK=""
}

test_temporary_mount() { # flat|nested
    local shape=$1
    setup_fixture
    if [[ $shape == nested ]]; then
        # Also accept tree output, such as lsblk --tree with these columns.
        jq '.blockdevices |= (. as $nodes | map(select(.type == "disk") |
            (.path | split("/") | last) as $disk |
            .children = [$nodes[] | select(.pkname == $disk)]))' \
            "$WORK/layout.json" >"$WORK/tree.json"
        mv "$WORK/tree.json" "$WORK/layout.json"
    fi
    if run_reconciler; then pass "$shape lsblk: unmounted ESP is reconciled"; else fail "$shape lsblk: unmounted ESP is reconciled"; fi
    if grep -Fqx -- "-o rw /dev/vda3 $WORK/run/esp" "$WORK/log"; then
        pass "$shape lsblk: mounts the ESP beside encrypted root"
    else
        fail "$shape lsblk: mounts the ESP beside encrypted root"
    fi
    [[ ! -e "$WORK/run/esp" && ! -L "$WORK/run/esp" ]] &&
        pass "$shape lsblk: temporary ESP mount is removed" || fail "$shape lsblk: temporary ESP mount is removed"
    cleanup; WORK=""
}

test_secure_boot_disabled_without_second_stage() {
    local output
    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi"
    printf '\x06\x00\x00\x00\x00' >"$WORK/efivars/SecureBoot"
    if output=$(SNOSI_TEST_MOUNTED_ESP=1 run_reconciler 2>&1); then
        pass "Secure Boot disabled without second stage succeeds"
    else
        fail "Secure Boot disabled without second stage succeeds"
    fi
    if [[ $output == 'snosi-bootc-bootloader-reconcile: Secure Boot is disabled and no shim second stage is installed; nothing to reconcile' ]]; then
        pass "Secure Boot disabled without second stage reports one skip line"
    else
        fail "Secure Boot disabled without second stage reports one skip line"
    fi
    if [[ $(cd "$WORK/esp/EFI/BOOT" && printf '%s\n' * | sort | tr '\n' ' ') == 'BOOTX64.EFI mmx64.efi ' ]]; then
        pass "Secure Boot disabled skip creates no second stage"
    else
        fail "Secure Boot disabled skip creates no second stage"
    fi
    if [[ ! -s "$WORK/log" ]]; then pass "Secure Boot disabled skip does not mount or sync"; else fail "Secure Boot disabled skip does not mount or sync"; fi
    cleanup; WORK=""
}

test_secure_boot_enabled_without_second_stage() {
    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi"
    printf '\x06\x00\x00\x00\x01' >"$WORK/efivars/SecureBoot"
    assert_missing_stage_fails "Secure Boot enabled"
    if [[ ! -e "$WORK/esp/EFI/BOOT/grubx64.efi" ]]; then
        pass "Secure Boot enabled failure creates no second stage"
    else
        fail "Secure Boot enabled failure creates no second stage"
    fi
    cleanup; WORK=""
}

# Assert an unknown state fails closed and creates no second stage. The caller
# prepares the fixture (without a second stage) and any env.
assert_unknown_state_fails_closed() { # description
    assert_missing_stage_fails "$1"
    if [[ ! -e "$WORK/esp/EFI/BOOT/grubx64.efi" ]]; then
        pass "$1 creates no second stage"
    else
        fail "$1 creates no second stage"
    fi
}

test_unreadable_secure_boot_state() {
    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi"
    rm -rf -- "$WORK/efivars"
    assert_unknown_state_fails_closed "missing efivars directory"
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/efivars/SecureBoot"
    SNOSI_TEST_EFIVARS_FSTYPE=sysfs assert_unknown_state_fails_closed "efivars directory that is not efivarfs"
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/efivars/SecureBoot"
    SNOSI_TEST_EFIVARS_STAT_FAIL=1 assert_unknown_state_fails_closed "failed efivarfs type check"
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/efivars/SecureBoot" "$WORK/efivars/BootCurrent"
    assert_unknown_state_fails_closed "empty efivarfs listing"
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/efivars/SecureBoot"
    if [[ $EUID -ne 0 ]]; then
        chmod 000 "$WORK/efivars"
        assert_unknown_state_fails_closed "unreadable efivars directory"
        chmod 755 "$WORK/efivars"
    else
        printf 'ok - unreadable efivars directory fails closed (skipped as root)\n'
    fi
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/efivars/SecureBoot"
    ln -s "$WORK/efivars/nonexistent-target" "$WORK/efivars/SecureBoot"
    assert_unknown_state_fails_closed "dangling Secure Boot symlink"
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/efivars/SecureBoot"
    mkdir "$WORK/efivars/SecureBoot"
    assert_unknown_state_fails_closed "Secure Boot directory"
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi"
    if [[ $EUID -ne 0 ]]; then
        chmod 000 "$WORK/efivars/SecureBoot"
        assert_unknown_state_fails_closed "unreadable Secure Boot variable"
        chmod 644 "$WORK/efivars/SecureBoot"
    else
        printf 'ok - unreadable Secure Boot variable fails closed (skipped as root)\n'
    fi
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi"
    printf '\x06\x00\x00\x00\x02' >"$WORK/efivars/SecureBoot"
    assert_unknown_state_fails_closed "non-boolean Secure Boot value"
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi"
    printf '\x06\x00\x00\x00' >"$WORK/efivars/SecureBoot"
    assert_unknown_state_fails_closed "truncated Secure Boot variable"
    cleanup; WORK=""

    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi"
    : >"$WORK/efivars/SecureBoot"
    assert_unknown_state_fails_closed "empty Secure Boot variable"
    cleanup; WORK=""
}

test_secure_boot_unsupported_without_second_stage() {
    local output
    setup_fixture
    rm -f -- "$WORK/esp/EFI/BOOT/grubx64.efi" "$WORK/efivars/SecureBoot"
    if output=$(SNOSI_TEST_MOUNTED_ESP=1 run_reconciler 2>&1); then
        pass "unsupported Secure Boot without second stage succeeds"
    else
        fail "unsupported Secure Boot without second stage succeeds"
    fi
    if [[ $output == 'snosi-bootc-bootloader-reconcile: firmware has no Secure Boot support (no SecureBoot variable in efivarfs) and no shim second stage is installed; nothing to reconcile' ]]; then
        pass "unsupported Secure Boot without second stage reports one skip line"
    else
        fail "unsupported Secure Boot without second stage reports one skip line"
    fi
    if [[ $(cd "$WORK/esp/EFI/BOOT" && printf '%s\n' * | sort | tr '\n' ' ') == 'BOOTX64.EFI mmx64.efi ' ]]; then
        pass "unsupported Secure Boot skip creates no second stage"
    else
        fail "unsupported Secure Boot skip creates no second stage"
    fi
    if [[ ! -s "$WORK/log" ]]; then pass "unsupported Secure Boot skip does not mount or sync"; else fail "unsupported Secure Boot skip does not mount or sync"; fi
    cleanup; WORK=""
}

test_secure_boot_unsupported_with_second_stage() {
    setup_fixture
    rm -f -- "$WORK/efivars/SecureBoot"
    if SNOSI_TEST_MOUNTED_ESP=1 run_reconciler; then
        pass "unsupported Secure Boot still reconciles an installed second stage"
    else
        fail "unsupported Secure Boot still reconciles an installed second stage"
    fi
    assert_same "unsupported Secure Boot installs the immutable source" "$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi" "$WORK/esp/EFI/BOOT/grubx64.efi"
    cleanup; WORK=""
}

test_secure_boot_disabled_with_second_stage() {
    setup_fixture
    printf '\x06\x00\x00\x00\x00' >"$WORK/efivars/SecureBoot"
    if SNOSI_TEST_MOUNTED_ESP=1 run_reconciler; then
        pass "Secure Boot disabled still reconciles an installed second stage"
    else
        fail "Secure Boot disabled still reconciles an installed second stage"
    fi
    assert_same "Secure Boot disabled installs the immutable source" "$WORK/root/usr/lib/snosi/bootc/systemd-bootx64.efi" "$WORK/esp/EFI/BOOT/grubx64.efi"
    cleanup; WORK=""
}

[[ -x "$RECONCILER" ]] || { echo "not ok - reconciler is not implemented yet" >&2; exit 1; }
test_noop
test_valid_update
test_existing_read_only_mount
test_bootctl_mount
test_invalid_bootctl_paths
test_invalid_bootctl_mounts
test_wrong_source_signer
test_wrong_temporary_copy
test_interrupted_write
test_failed_durability_sync
test_rollback
test_missing_or_ambiguous_esp
test_temporary_mount flat
test_temporary_mount nested
test_secure_boot_disabled_without_second_stage
test_secure_boot_enabled_without_second_stage
test_secure_boot_unsupported_without_second_stage
test_secure_boot_unsupported_with_second_stage
test_unreadable_secure_boot_state
test_secure_boot_disabled_with_second_stage

[[ $FAIL -eq 0 ]] || exit 1
printf 'bootloader reconciliation fixtures passed (%d assertions)\n' "$PASS"
