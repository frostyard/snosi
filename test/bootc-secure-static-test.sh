#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Static contract for the bootc-only secure composition (Task 4).
# shellcheck disable=SC2016 # Exact literal source assertion below.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
secure="$root/shared/bootc-secure/mkosi.conf"
tree="$root/shared/bootc-secure/tree"
package_manager="$root/shared/bootc-secure/package-manager"
artifact_validator="$root/test/bootc-secure-artifact-test.sh"

# Since bootc 1.17.4 (upstream commit cbd34248659c3c95de03032de3d2c5f6a1f92e1b,
# "sd-boot: Pick loader.conf from the image"), bootc copies this image file
# after `bootctl install` and no longer writes `timeout 5`. Without the file
# the systemd-boot menu is hidden. Both suites pin a later build, so the shared
# tree ships it once.
loader_conf_path=usr/lib/bootc/install/systemd-boot/loader.conf
shared_loader_conf="$tree/$loader_conf_path"
forky_loader_conf="$root/shared/bootc-secure/suite/forky/tree/$loader_conf_path"
if [[ ! -f $shared_loader_conf || "$(cat "$shared_loader_conf")" != "timeout 5" ]] ||
        [[ $(wc -l <"$shared_loader_conf") -ne 1 ]]; then
    echo "the shared secure tree must ship $loader_conf_path with exactly 'timeout 5'" >&2
    exit 1
fi
if [[ -e $forky_loader_conf || -L $forky_loader_conf ]]; then
    echo "the forky secure tree must not ship $loader_conf_path; the shared tree reaches both suites" >&2
    exit 1
fi

# Upstream sysupdate timers have no default OS transfer on bootc images, and
# sysexts update through updex. All three masks (systemd 262 adds
# systemd-sysupdate-update.timer) must be unconditional, not hidden in a branch.
for timer in systemd-sysupdate.timer systemd-sysupdate-reboot.timer \
    systemd-sysupdate-update.timer; do
    if ! grep -Fqx "ln -sf /dev/null /etc/systemd/system/$timer" \
        "$root/shared/outformat/image/finalize/mkosi.finalize.chroot"; then
        echo "image finalize must mask $timer unconditionally" >&2
        exit 1
    fi
done

# updex is the only sysext updater (updex ADR-0016). Base enables its update
# timer through 05-updex.preset, so that preset must carry the exact enable
# line and the image finalize must NOT mask the timer: an /etc mask wins over
# the preset and would leave every install without automatic sysext updates.
updex_preset="$root/mkosi.images/base/mkosi.extra/usr/lib/systemd/system-preset/05-updex.preset"
grep -Fqx 'enable updex-update.timer' "$updex_preset"
if sed 's/#.*//' "$root/shared/outformat/image/finalize/mkosi.finalize.chroot" |
    grep -F 'updex-update.timer' >/dev/null; then
    echo "image finalize must not mask updex-update.timer" >&2
    exit 1
fi

# Live validation executes the candidate image's pinned bootc through Podman;
# it must not depend on an independently installed host bootc.
grep -Fq 'for command in buildah jq objcopy objdump openssl podman sbverify; do' \
    "$artifact_validator"
if grep -Eq '^for command in .*\bbootc\b' "$artifact_validator"; then
    echo "bootc secure artifact validation must use candidate-image bootc, not host bootc" >&2
    exit 1
fi

# Exercise the exact initramfs generator with forced GPT discovery. This catches
# missing binaries and cryptsetup build support, but deliberately does not claim
# to reproduce production EFI discovery or the runtime failure in issue 517.
grep -Fq "SYSTEMD_PROC_CMDLINE='root=gpt-auto-force'" "$artifact_validator"
grep -Fq 'chroot "$initrd_root" "$generator"' "$artifact_validator"
grep -Fq 'late/systemd-cryptsetup@root.service' "$artifact_validator"
grep -Fq "'/dev/gpt-auto-root-luks'" "$artifact_validator"
grep -Fq 'objcopy --dump-section ".initrd=$initrd" "$uki" "$scratch/uki.copy"' \
    "$artifact_validator"
grep -Fq 'gpt_auto_fixture' "$artifact_validator"
grep -Fq 'SNOSI_REQUIRE_GPT_AUTO_VALIDATION=1' \
    "$root/.github/workflows/build-images.yml"
grep -Fq 'sudo apt-get install --yes --no-install-recommends dracut-core zstd' \
    "$root/.github/workflows/build-images.yml"
grep -Fq 'if ! (' "$artifact_validator"
grep -Fq 'Error: failed to unpack the UKI initramfs with lsinitrd' \
    "$artifact_validator"
grep -Fq "ExecStart=/usr/bin/systemd-cryptsetup attach 'root' '/dev/gpt-auto-root-luks' '' ''" \
    "$artifact_validator"

# Issue 517: systemd 258 moved the gpt-auto-root/-luks udev symlink rules into
# 90-image-dissect.rules, which Trixie's dracut 106 does not install. The secure
# tree must force it into the initramfs, and the artifact validator must fail
# any initramfs that cannot create /dev/gpt-auto-root-luks.
gpt_auto_dracut_conf="$tree/usr/lib/dracut/dracut.conf.d/35-gpt-auto-udev-rules.conf"
[[ -f "$gpt_auto_dracut_conf" ]]
grep -Fqx 'install_items+=" /usr/lib/udev/rules.d/90-image-dissect.rules "' \
    "$gpt_auto_dracut_conf"
grep -Fq 'SYMLINK+="gpt-auto-root-luks"' "$artifact_validator"
grep -Fq 'no udev rule creating /dev/gpt-auto-root-luks' "$artifact_validator"

# Issue 1378: dracut 113 copies NvPCR definitions before the rootfs masks
# exist. The module masks those definitions without disabling TPM setup or
# PCR units, and the artifact validator checks the masks in the UKI.
nvpcr_dracut_conf="$tree/usr/lib/dracut/dracut.conf.d/36-nvpcr-mask.conf"
[[ -f "$nvpcr_dracut_conf" ]]
grep -Fqx 'add_dracutmodules+=" snosi-nvpcr-mask "' "$nvpcr_dracut_conf"
nvpcr_dracut_module="$tree/usr/lib/dracut/modules.d/90snosi-nvpcr-mask/module-setup.sh"
[[ -x "$nvpcr_dracut_module" ]]
grep -Fq '"$initdir"/usr/lib/nvpcr/*.nvpcr' "$nvpcr_dracut_module"
grep -Fq 'ln -sfn /dev/null "$initdir/etc/nvpcr/' "$nvpcr_dracut_module" || {
    echo "issue 1378: the initrd NvPCR module must create /dev/null masks" >&2
    exit 1
}
# Strip only comments that start a line or follow whitespace: a bare '#'
# also appears in parameter expansions such as ${definition##*/}.
nvpcr_module_code=$(sed -E 's/(^|[[:space:]])#.*//' "$nvpcr_dracut_module")
if grep -Fq 'systemd-tpm2-setup' <<<"$nvpcr_module_code"; then
    echo "the initrd NvPCR module must not touch systemd-tpm2-setup; SRK setup is required" >&2
    exit 1
fi
if grep -Fq 'pcrphase' <<<"$nvpcr_module_code"; then
    echo "the initrd NvPCR module must not touch pcrphase; the signed PCR 11 policy is required" >&2
    exit 1
fi
if grep -Fq 'pcrextend' <<<"$nvpcr_module_code"; then
    echo "the initrd NvPCR module must not touch pcrextend; the signed PCR 11 policy is required" >&2
    exit 1
fi
if grep -Eq '^[[:space:]]*echo' <<<"$nvpcr_module_code"; then
    echo "the initrd NvPCR module must not print dracut dependencies" >&2
    exit 1
fi
grep -Fqx '    validate_initrd_nvpcr_masks "$initrd_root" || return 1' "$artifact_validator"
grep -Eq '^[[:space:]]+FIXTURE_NVPCR=unmasked validate_gpt_auto_cryptsetup 2>&1\)$' "$artifact_validator"
grep -Fq 'has no etc/nvpcr/' "$artifact_validator"
grep -Eq '^[[:space:]]+nvpcr_mask_negative_fixture$' "$artifact_validator"
grep -Fq -- '--nvpcr-negative-fixtures' "$root/test/bootc-secure-artifact-negative-test.sh"

# systemd 261 cannot migrate its NvPCR anchor between PCR signing keys, and a
# replaced TPM makes the anchor unreadable outright. The secure bootc profiles
# do not consume NvPCR attestation, so the stale-anchor consumers are masked --
# on the bootc profiles.
#
# Unmasked, they fail permanently after a TPM replacement:
#     TPM key integrity check failed. Key most likely does not belong to this TPM.
# leaving a recovered system degraded forever. Observed on run 31235071207.
#
# Masks are /dev/null symlinks in the shipped tree. SRK setup and the signed-PCR-11 LUKS
# path are deliberately NOT masked -- those are load-bearing.
for masked in systemd-pcrproduct.service 'systemd-pcrlogin@.service'; do
    mask="$tree/usr/lib/systemd/system/$masked"
    [[ -L "$mask" && $(readlink "$mask") == /dev/null ]] || {
        echo "bootc secure tree must mask $masked with a /dev/null symlink" >&2
        exit 1
    }
done
for kept in systemd-tpm2-setup.service systemd-tpm2-setup-early.service; do
    [[ -e "$tree/usr/lib/systemd/system/$kept" ]] && {
        echo "bootc secure tree must NOT mask $kept; SRK setup is required" >&2
        exit 1
    }
done

# Masking the two consumer units is NOT sufficient, and assuming it was cost a
# live run. systemd-tpm2-setup{,-early} also reach for the anchor --
# "Failed to acquire anchor secret: Object is remote" -- and they cannot be
# masked because SRK setup is required. Removing the DEFINITIONS is what stops
# anything asking for an anchor at all. systemd 262 removed the anchor but still needs the masks: see the
# finalize script.
nvpcr_finalize="$root/shared/bootc-secure/finalize/disable-nvpcr.chroot"
[[ -x "$nvpcr_finalize" ]] || {
    echo "bootc secure must ship an executable disable-nvpcr finalize script" >&2
    exit 1
}
grep -Fq '/usr/lib/nvpcr/*.nvpcr' "$nvpcr_finalize"
grep -Fq 'ln -sfn /dev/null "/etc/nvpcr/' "$nvpcr_finalize"
grep -Fq 'FinalizeScripts=%D/shared/bootc-secure/finalize/disable-nvpcr.chroot' \
    "$root/shared/bootc-secure/mkosi.conf"
# SRK setup must survive: the finalize must not mask those units either.
# Comments are stripped first -- the script explains at length WHY it leaves
# systemd-tpm2-setup alone, and that prose must not trip the guard against
# touching it. (A grep that matches its own documentation is a recurring shape
# in this repo; it already caught the ssh_private_key check once.)
if sed 's/#.*//' "$nvpcr_finalize" | grep -F 'systemd-tpm2-setup' >/dev/null; then
    echo "disable-nvpcr must not touch systemd-tpm2-setup; SRK setup is required" >&2
    exit 1
fi

[[ -f "$secure" ]]
[[ -f "$package_manager/etc/apt/sources.list.d/forky.sources" ]]
[[ -f "$package_manager/etc/apt/preferences.d/forky" ]]
grep -q '^Suites: forky$' "$package_manager/etc/apt/sources.list.d/forky.sources"
grep -q '^Pin: release n=forky$' "$package_manager/etc/apt/preferences.d/forky"
grep -q '^Pin-Priority: 50$' "$package_manager/etc/apt/preferences.d/forky"

# The selected systemd family must come from one suite, including every ABI
# companion that bootc, cryptsetup, and the bootloader use.
for package in libnss-myhostname libnss-mymachines libnss-systemd \
    libpam-systemd libsystemd-shared libsystemd0 libudev1 systemd \
    systemd-boot systemd-boot-efi systemd-boot-tools systemd-container \
    systemd-coredump systemd-cryptsetup systemd-repart systemd-resolved systemd-sysv \
    systemd-timesyncd systemd-tpm systemd-ukify udev; do
    grep -qE "^(Packages=|[[:space:]]*)$package/forky$" "$secure"
done

# shim-signed is already supplied by the shared base image. Keeping it out of
# this fragment avoids a resolved duplicate while every bootc profile retains
# the package through its mandatory base dependency.
grep -qE '^(Packages=|[[:space:]]*)shim-signed$' \
    "$root/mkosi.images/base/mkosi.conf"
if grep -qE '^(Packages=|[[:space:]]*)shim-signed$' "$secure"; then
    echo "bootc secure fragment must not duplicate base shim-signed" >&2
    exit 1
fi

# TPM recovery and Task 5's UKI assembly dependencies are explicit rather than
# relying on incidental dependencies.
for package in mokutil cryptsetup cryptsetup-bin tpm2-tools \
    sbsigntool openssl; do
    grep -qE "^(Packages=|[[:space:]]*)$package$" "$secure"
done

# Directory-format bootc profiles do not build a UKI through mkosi, so
# KernelCommandLine= is inert. The pinned bootc reads sorted *.toml files
# from /usr/lib/bootc/kargs.d; its strict schema requires a kargs array.
if grep -q '^KernelCommandLine=' "$secure"; then
    echo "bootc secure fragment must use bootc kargs.d, not mkosi KernelCommandLine=" >&2
    exit 1
fi
# The same holds for every product input: a KernelCommandLine= line there
# reaches no bootc product (the dead Snow splash line, ADR-0033). Kernel
# arguments of a product come only from sealed_cmdline() in assemble-uki.sh.
# The Firn installer ISO is not a bootc product and keeps its own.
# The file list must come from git and must contain the product
# compositions, so the guard cannot pass on an empty list.
conf_files=$(git -C "$root" ls-files -- '*.conf') || {
    echo "KernelCommandLine= guard: git ls-files failed" >&2; exit 1;
}
conf_files=$(grep -Ev '^(mkosi\.profiles|shared)/firn-installer/' <<<"$conf_files") || true
for required in shared/composition/snow/mkosi.conf shared/composition/sundog/mkosi.conf \
    shared/composition/floe/mkosi.conf; do
    grep -Fqx "$required" <<<"$conf_files" || {
        echo "KernelCommandLine= guard: file list lacks $required" >&2; exit 1;
    }
done
mapfile -t conf_list <<<"$conf_files"
set +e
kcl_hits=$(cd "$root" && grep -ln '^KernelCommandLine=' -- "${conf_list[@]}")
kcl_status=$?
set -e
if [[ $kcl_status -eq 0 ]]; then
    echo "mkosi KernelCommandLine= reaches no bootc product; seal arguments in assemble-uki.sh (ADR-0033):" >&2
    printf '  %s\n' "$kcl_hits" >&2
    exit 1
elif [[ $kcl_status -ne 1 ]]; then
    echo "KernelCommandLine= guard: grep failed (status $kcl_status)" >&2
    exit 1
fi
echo "KernelCommandLine= guard: checked ${#conf_list[@]} .conf files"
kargs="$tree/usr/lib/bootc/kargs.d/10-lockdown.toml"
[[ -f "$kargs" ]]
grep -Fqx 'kargs = ["lockdown=integrity"]' "$kargs"

# kargs.d never reaches a Type #2 UKI, and the linux-surface kernel does not
# raise lockdown under Secure Boot. Both shapes seal lockdown=integrity;
# Plymouth products also seal splash quiet (ADR-0027, ADR-0033).
assembler="$root/shared/bootc-secure/assemble-uki.sh"
sealed_definition=$(awk '/^sealed_cmdline\(\)/ { inside = 1 } inside { print } inside && /^}/ { exit }' "$assembler")
if ! grep -Fq "printf 'rw composefs=?%s lockdown=integrity'" <<<"$sealed_definition" ||
    ! grep -Fq "printf 'rw composefs=?%s lockdown=integrity splash quiet'" <<<"$sealed_definition" ||
    ! grep -q '^rootfs_ships_plymouth() {' "$assembler"; then
    echo "assemble-uki.sh must define both sealed lockdown shapes and rootfs_ships_plymouth (ADR-0027, ADR-0033)" >&2
    exit 1
fi

[[ -s "$root/shared/native-ab/keys/mok-2026.crt" ]]
[[ -s "$root/shared/native-ab/keys/pcr-signing-2026.pub" ]]
grep -q '^ExtraTrees=%D/shared/native-ab/keys/mok-2026.crt:/usr/lib/snosi/mok.crt$' "$secure"
grep -q '^ExtraTrees=%D/shared/native-ab/keys/pcr-signing-2026.pub:/usr/lib/snosi/pcr-signing.pub$' "$secure"

contract="$tree/usr/lib/snosi/bootc-secure.json"
[[ -f "$contract" ]]
# shellcheck source=shared/bootc-secure/compatibility.sh
source "$root/shared/bootc-secure/compatibility.sh"
snosi_bootc_secure_load_compatibility "$contract"
[[ $BOOTC_SECURE_VERSION == "$(jq -er '.assembly.bootc_version' "$contract")" ]]
[[ $BOOTC_SECURE_ASSEMBLY_COMPATIBILITY == \
    "bootc-$BOOTC_SECURE_VERSION-storage-digest-v1" ]]

compatibility_fixture=$(mktemp)
pin_fixture=$(mktemp)
trap 'rm -f "${compatibility_fixture:-}" "${pin_fixture:-}"' EXIT
jq '.installer.minimum_versions.bootc = "9.9.9"' "$contract" \
    >"$compatibility_fixture"
if snosi_bootc_secure_load_compatibility "$compatibility_fixture" 2>/dev/null; then
    echo "inconsistent bootc compatibility contract was accepted" >&2
    exit 1
fi

# SNOSI_BOOTC_SECURE_SUITE selects the contract and the tag form (ADR-0038).
# Unset or empty is trixie; only trixie and forky are known; any other value
# fails closed in every helper.
suite_fail() { echo "compatibility.sh suite helpers: $*" >&2; exit 1; }
[[ $(env -u SNOSI_BOOTC_SECURE_SUITE bash -c \
    'source "$1"; snosi_bootc_secure_suite' _ "$root/shared/bootc-secure/compatibility.sh") == trixie ]] ||
    suite_fail "unset suite is not trixie"
[[ $(SNOSI_BOOTC_SECURE_SUITE='' snosi_bootc_secure_suite) == trixie ]] ||
    suite_fail "empty suite is not trixie"
[[ $(SNOSI_BOOTC_SECURE_SUITE=forky snosi_bootc_secure_suite) == forky ]] ||
    suite_fail "forky suite is not forky"
for bogus in sid Forky 'trixie ' bookworm; do
    if SNOSI_BOOTC_SECURE_SUITE=$bogus snosi_bootc_secure_suite >/dev/null 2>&1; then
        suite_fail "suite '$bogus' was accepted"
    fi
    if SNOSI_BOOTC_SECURE_SUITE=$bogus snosi_bootc_secure_contract_path "$root" >/dev/null 2>&1; then
        suite_fail "suite '$bogus' has a contract path"
    fi
    if SNOSI_BOOTC_SECURE_SUITE=$bogus snosi_bootc_secure_valid_version_tag 20260301000000 2>/dev/null ||
            SNOSI_BOOTC_SECURE_SUITE=$bogus snosi_bootc_secure_valid_version_tag forky-20260301000000 2>/dev/null; then
        suite_fail "suite '$bogus' accepted a tag"
    fi
done
[[ $(SNOSI_BOOTC_SECURE_SUITE='' snosi_bootc_secure_contract_path "$root") == "$contract" ]] ||
    suite_fail "trixie contract path is not shared/bootc-secure/tree"
suite_forky_contract=$(SNOSI_BOOTC_SECURE_SUITE=forky snosi_bootc_secure_contract_path "$root")
[[ $suite_forky_contract == "$root/shared/bootc-secure/suite/forky/tree/usr/lib/snosi/bootc-secure.json" ]] ||
    suite_fail "forky contract path is not shared/bootc-secure/suite/forky/tree"
(snosi_bootc_secure_load_compatibility "$suite_forky_contract") ||
    suite_fail "forky contract does not load"
for tag in 20260301000000 forky-20260301000000 2026030100000 forky-2026030100000 \
    forky20260301000000 trixie-20260301000000 latest forky '' 20260301000000-forky \
    $'20260301000000\n'; do
    trixie_ok=0; forky_ok=0
    SNOSI_BOOTC_SECURE_SUITE='' snosi_bootc_secure_valid_version_tag "$tag" && trixie_ok=1
    SNOSI_BOOTC_SECURE_SUITE=forky snosi_bootc_secure_valid_version_tag "$tag" && forky_ok=1
    case $tag in
        20260301000000) expected="1 0" ;;
        forky-20260301000000) expected="0 1" ;;
        *) expected="0 0" ;;
    esac
    [[ "$trixie_ok $forky_ok" == "$expected" ]] ||
        suite_fail "tag '$tag' gave trixie=$trixie_ok forky=$forky_ok, expected $expected"
done

python3 - "$contract" <<'PY'
import json
import sys

with open(sys.argv[1]) as f:
    contract = json.load(f)

bootc_version = contract["assembly"]["bootc_version"]
assert {key: contract[key] for key in (
    "schema", "mok_certificate", "pcr_public_key", "encrypted_root_mapper",
    "systemd_suite", "assembly",
)} == {
    "schema": 1,
    "mok_certificate": "/usr/lib/snosi/mok.crt",
    "pcr_public_key": "/usr/lib/snosi/pcr-signing.pub",
    "encrypted_root_mapper": "root",
    "systemd_suite": "forky",
    "assembly": {
        "compatibility": f"bootc-{bootc_version}-storage-digest-v1",
        "bootc_version": bootc_version,
        "storage_digest_command": "bootc container compute-composefs-digest-from-storage",
        "ukify": "direct-two-pass",
    },
}
assert contract["installer"]["minimum_versions"]["bootc"] == bootc_version
PY

reconciler="$tree/usr/libexec/snosi-bootc-bootloader-reconcile"
unit="$tree/usr/lib/systemd/system/snosi-bootc-bootloader-reconcile.service"
wants="$tree/usr/lib/systemd/system/multi-user.target.wants/snosi-bootc-bootloader-reconcile.service"
[[ -x "$reconciler" && -f "$unit" && -L "$wants" ]]
grep -Fqx 'ExecStart=/usr/libexec/snosi-bootc-bootloader-reconcile' "$unit"
grep -Fqx 'After=local-fs.target' "$unit"
grep -Fqx 'Before=shutdown.target' "$unit"
if grep -q '^\[Install\]' "$unit"; then
    echo "bootloader reconciler must use static /usr activation, not [Install]" >&2
    exit 1
fi
[[ "$(readlink "$wants")" == ../snosi-bootc-bootloader-reconcile.service ]]
grep -Fq '/usr/lib/snosi/bootc/systemd-bootx64.efi' "$root/shared/bootc-secure/assemble-uki.sh"
grep -Fq 'snosi_esp_resolve "$RUN_DIR" root' "$reconciler"
grep -Fq '/usr/lib/snosi/esp.sh' "$reconciler"

# Secure assembly uses bootc's hidden storage-digest command, so each suite
# keeps one validated Frostyard bootc/libostree package pair under its signed
# contract: a floating entry lets an APT index advance change the package
# without review. Each suite pins its pair in its own fragment (ADR-0037).
# Both suites pin 1.17.5/2026.7 (build 202611241429). Trixie pins its pair
# in shared/packages/bootc/trixie.conf, with the contract in
# shared/bootc-secure/tree. Forky pins its pair in
# shared/packages/bootc/forky.conf, with its own contract copy in
# shared/bootc-secure/suite/forky/tree. The evidence of each pair is in
# docs/bootc-secure-assembly-compatibility.md.
# History of the trixie pin: run 40245723511 built all four rootfs products
# and then failed with `expected bootc 1.16.8, observed bootc 1.17.1`; run
# 40229646374 built the 1.16.8/2026.3 pair in all four products. The
# 1.17.1/2026.5 pair (runs 40315411491 and 40370164077, lab run
# run-snow-bootc-lifecycle-l6596) is history too. The 1.17.3/2026.6 pair
# carries ostree 2026.6's ostree#3681 static-delta Flatpak fix, and main run
# 41939252558 was its secure revalidation. That trixie 1.17.3/2026.6 pair,
# the forky 1.17.4/2026.6 pair and the 1.17.4/2026.7 pair of both suites
# (build 202611180102, trixie main run 45111303366) are history too.
# Revalidate the complete pair of a suite whenever either package of that
# suite changes.
#
# These checks enforce selector values and agreement with
# assembly.bootc_version only; they cannot show that revalidation happened.
bootc_packages="$root/shared/packages/bootc/mkosi.conf"
bootc_trixie="$root/shared/packages/bootc/trixie.conf"
bootc_forky="$root/shared/packages/bootc/forky.conf"
forky_contract="$root/shared/bootc-secure/suite/forky/tree/usr/lib/snosi/bootc-secure.json"
trixie_bootc_pin=1.17.5-frostyard202611241429~deb13
trixie_libostree_pin=2026.7-frostyard202611241429~deb13
forky_bootc_pin=1.17.5-frostyard202611241429~deb14
forky_libostree_pin=2026.7-frostyard202611241429~deb14

bootc_package_entries() { # mkosi-conf
    # Entries of the fragment's Packages= list, one per line. Indented comments
    # inside the continuation belong to the list and must not end it.
    awk '
        /^Packages=/ { print substr($0, 10); in_packages = 1; next }
        in_packages && /^[[:space:]]*#/ { next }
        in_packages && /^[[:space:]]+[^[:space:]]/ {
            sub(/^[[:space:]]+/, ""); print; next
        }
        { in_packages = 0 }
    ' "$1"
}

check_bootc_pair_pins() { # mkosi-conf bootc-pin libostree-pin
    local file=$1 entries entry package pinned
    entries=$(bootc_package_entries "$file")
    for entry in "bootc=$2" "libostree-1-1=$3"; do
        package=${entry%%=*}
        pinned=$(grep -E "^${package}(=.*)?$" <<<"$entries" || true)
        if [[ $pinned != "$entry" ]]; then
            echo "${file#"$root"/} must select exactly $entry (found: ${pinned:-none})" >&2
            return 1
        fi
    done
}

# The pinned bootc upstream version and the assembly contract name one version.
check_bootc_contract_version() { # mkosi-conf contract
    local file=$1 upstream pinned
    upstream=$(jq -er '.assembly.bootc_version' "$2")
    pinned=$(sed -n 's/^bootc=\([0-9][0-9.]*\)-[^[:space:]]*$/\1/p' \
        <<<"$(bootc_package_entries "$file")")
    if [[ $pinned != "$upstream" ]]; then
        echo "bootc pin ($pinned) must agree with .assembly.bootc_version ($upstream)" >&2
        return 1
    fi
}

# A suite fragment applies to its own suite only: its first section is its one
# [Match] section, and that section holds exactly Release=<suite>.
check_suite_fragment_match() { # mkosi-conf suite
    local found
    found=$(awk '
        /^[[:space:]]*(#|$)/ { next }
        /^\[/ {
            sections++
            if (sections == 1 && $0 != "[Match]") { print "first section " $0; exit }
            if (sections > 1 && $0 == "[Match]") { print "second [Match]"; exit }
            in_match = ($0 == "[Match]")
            next
        }
        in_match { print }
    ' "$1")
    if [[ $found != "Release=$2" ]]; then
        echo "${1#"$root"/} must have one [Match] section with only Release=$2 (found: ${found:-none})" >&2
        return 1
    fi
}

# The shared fragment holds no suite-specific selector: no bootc or
# libostree-1-1 entry and no libgpgme. mkosi cannot remove a list item, so an
# entry there would reach both suites.
check_shared_bootc_fragment() { # mkosi-conf
    local leaked
    leaked=$(bootc_package_entries "$1" | grep -E '^(bootc|libostree-1-1|libgpgme)' || true)
    if [[ -n $leaked ]]; then
        echo "${1#"$root"/} must not select a suite-specific package: $(paste -sd' ' - <<<"$leaked")" >&2
        return 1
    fi
}

# Each suite installs the libgpgme of its own suite and not the other one.
check_suite_libgpgme() { # mkosi-conf wanted unwanted
    local entries
    entries=$(bootc_package_entries "$1")
    if ! grep -Fqx "$2" <<<"$entries" || grep -Eq "^$3([=/].*)?$" <<<"$entries"; then
        echo "${1#"$root"/} must select $2 and not $3" >&2
        return 1
    fi
}

# The forky contract is the trixie contract with the forky bootc version: only
# the three fields that move with bootc may differ.
check_contract_twin() { # trixie-contract forky-contract
    local filter='del(.assembly.bootc_version, .assembly.compatibility, .installer.minimum_versions.bootc)'
    if [[ "$(jq -S "$filter" "$1")" != "$(jq -S "$filter" "$2")" ]]; then
        echo "${2#"$root"/} must equal ${1#"$root"/} except the three bootc version fields" >&2
        return 1
    fi
}

grep -Fqx 'Include=%D/shared/packages/bootc/trixie.conf' "$bootc_packages" || {
    echo "shared/packages/bootc/mkosi.conf must include trixie.conf" >&2
    exit 1
}
grep -Fqx 'Include=%D/shared/packages/bootc/forky.conf' "$bootc_packages" || {
    echo "shared/packages/bootc/mkosi.conf must include forky.conf" >&2
    exit 1
}
check_suite_fragment_match "$bootc_trixie" trixie
check_suite_fragment_match "$bootc_forky" forky
check_shared_bootc_fragment "$bootc_packages"
check_suite_libgpgme "$bootc_trixie" libgpgme11t64 libgpgme45
check_suite_libgpgme "$bootc_forky" libgpgme45 libgpgme11t64
check_bootc_pair_pins "$bootc_trixie" "$trixie_bootc_pin" "$trixie_libostree_pin"
check_bootc_pair_pins "$bootc_forky" "$forky_bootc_pin" "$forky_libostree_pin"
check_bootc_contract_version "$bootc_trixie" "$contract"
check_bootc_contract_version "$bootc_forky" "$forky_contract"
snosi_bootc_secure_load_compatibility "$forky_contract"
[[ $BOOTC_SECURE_VERSION == "${forky_bootc_pin%%-*}" ]]
check_contract_twin "$contract" "$forky_contract"

# The forky contract tree is a forky-only fragment that comes after
# shared/bootc-secure/tree, so its bootc-secure.json wins on forky. The
# isolation pin (the low-priority forky source) applies to trixie builds only.
# test/suite-isolation-test.sh checks the resolved order.
bootc_secure_trixie="$root/shared/bootc-secure/trixie.conf"
bootc_secure_forky="$root/shared/bootc-secure/forky.conf"
check_suite_fragment_match "$bootc_secure_trixie" trixie
check_suite_fragment_match "$bootc_secure_forky" forky
grep -Fqx 'SandboxTrees=%D/shared/bootc-secure/package-manager' "$bootc_secure_trixie"
grep -Fqx 'ExtraTrees=%D/shared/bootc-secure/suite/forky/tree' "$bootc_secure_forky"
if grep -Eq '^SandboxTrees=' "$secure"; then
    echo "shared/bootc-secure/mkosi.conf must not set SandboxTrees=; the isolation pin is trixie-only" >&2
    exit 1
fi
tree_line=$(grep -nFx 'ExtraTrees=%D/shared/bootc-secure/tree' "$secure" | cut -d: -f1)
forky_line=$(grep -nFx 'Include=%D/shared/bootc-secure/forky.conf' "$secure" | cut -d: -f1)
if [[ -z $tree_line || -z $forky_line ]] || ((forky_line < tree_line)); then
    echo "shared/bootc-secure/mkosi.conf must include forky.conf after ExtraTrees=%D/shared/bootc-secure/tree" >&2
    exit 1
fi
grep -Fqx 'Include=%D/shared/bootc-secure/trixie.conf' "$secure"

# Negative cases: a removed or floating pin, a pin that disagrees with the
# assembly contract, a fragment that matches the wrong suite, a suite selector
# in the shared fragment, the wrong libgpgme, and a forky contract that drifts
# from the trixie contract must each be rejected by the check that owns them.
sed '/^[[:space:]]*libostree-1-1=/d' "$bootc_trixie" >"$pin_fixture"
if check_bootc_pair_pins "$pin_fixture" "$trixie_bootc_pin" "$trixie_libostree_pin" 2>/dev/null; then
    echo "a removed libostree pin was accepted" >&2
    exit 1
fi
sed 's/^Packages=bootc=.*$/Packages=bootc/' "$bootc_trixie" >"$pin_fixture"
if check_bootc_pair_pins "$pin_fixture" "$trixie_bootc_pin" "$trixie_libostree_pin" 2>/dev/null; then
    echo "a floating bootc entry was accepted" >&2
    exit 1
fi
if check_bootc_pair_pins "$bootc_trixie" "$forky_bootc_pin" "$forky_libostree_pin" 2>/dev/null; then
    echo "the trixie pair was accepted as the forky pair" >&2
    exit 1
fi
sed 's/^Packages=bootc=.*$/Packages=bootc=1.18.0-frostyard202610252315~deb13/' \
    "$bootc_trixie" >"$pin_fixture"
if check_bootc_contract_version "$pin_fixture" "$contract" 2>/dev/null; then
    echo "a bootc pin that disagrees with the assembly contract was accepted" >&2
    exit 1
fi
# Both suites now use the same upstream bootc version and contract.
check_bootc_contract_version "$bootc_forky" "$contract"
sed 's/^Release=forky$/Release=trixie/' "$bootc_forky" >"$pin_fixture"
if check_suite_fragment_match "$pin_fixture" forky 2>/dev/null; then
    echo "a forky fragment that matches trixie was accepted" >&2
    exit 1
fi
sed 's/^Release=forky$/Release=forky\nDistribution=debian/' "$bootc_forky" >"$pin_fixture"
if check_suite_fragment_match "$pin_fixture" forky 2>/dev/null; then
    echo "a fragment with a second [Match] line was accepted" >&2
    exit 1
fi
sed 's/^Packages=bubblewrap$/Packages=bubblewrap\n          libgpgme11t64/' \
    "$bootc_packages" >"$pin_fixture"
if check_shared_bootc_fragment "$pin_fixture" 2>/dev/null; then
    echo "a libgpgme entry in the shared bootc fragment was accepted" >&2
    exit 1
fi
sed 's/^Packages=bubblewrap$/Packages=bootc=1.17.5-frostyard202611241429~deb13\n          bubblewrap/' \
    "$bootc_packages" >"$pin_fixture"
if check_shared_bootc_fragment "$pin_fixture" 2>/dev/null; then
    echo "a bootc pin in the shared bootc fragment was accepted" >&2
    exit 1
fi
sed 's/^\([[:space:]]*\)libgpgme45$/\1libgpgme11t64/' "$bootc_forky" >"$pin_fixture"
if check_suite_libgpgme "$pin_fixture" libgpgme45 libgpgme11t64 2>/dev/null; then
    echo "the trixie libgpgme in the forky fragment was accepted" >&2
    exit 1
fi
jq '.installer.minimum_versions.cosign = "9.9.9"' "$forky_contract" >"$pin_fixture"
if check_contract_twin "$contract" "$pin_fixture" 2>/dev/null; then
    echo "a forky contract that drifts from the trixie contract was accepted" >&2
    exit 1
fi
jq '.installer.minimum_versions.bootc = "1.17.4"' "$forky_contract" >"$pin_fixture"
if snosi_bootc_secure_load_compatibility "$pin_fixture" 2>/dev/null; then
    echo "an inconsistent forky contract was accepted" >&2
    exit 1
fi

# The pair guard runs inside every OCI bootc image (PR mechanics and main
# secure builds). It shows that the shipped bootc matches the contract, that
# the hidden storage-digest command exists, and that libostree-1-1 is at least
# the ostree#3681 floor: with libostree 2026.5 a system Flatpak update that
# applies a static delta fails. Each pinned libostree must meet that floor.
pair_guard="$root/shared/packages/bootc/finalize/bootc-pair.chroot"
[[ -x $pair_guard ]] || {
    echo "the bootc fragment must ship an executable bootc-pair finalize script" >&2
    exit 1
}
grep -Fqx 'FinalizeScripts=%D/shared/packages/bootc/finalize/bootc-pair.chroot' \
    "$bootc_packages" || {
    echo "shared/packages/bootc/mkosi.conf must run the bootc-pair finalize script" >&2
    exit 1
}
ostree_floor=$(sed -n 's/^readonly OSTREE_FLOOR=\([0-9.]*\)$/\1/p' "$pair_guard")
[[ -n $ostree_floor ]] || { echo "bootc-pair must name OSTREE_FLOOR" >&2; exit 1; }
for libostree_pin in "$trixie_libostree_pin" "$forky_libostree_pin"; do
    dpkg --compare-versions "$libostree_pin" ge "$ostree_floor" || {
        echo "libostree pin $libostree_pin is older than the ostree#3681 floor $ostree_floor" >&2
        exit 1
    }
done

pair_stub=$(mktemp -d)
trap 'rm -rf "${compatibility_fixture:-}" "${pin_fixture:-}" "${pair_stub:-}"' EXIT
cat >"$pair_stub/bootc" <<'STUB'
#!/bin/bash
case "$*" in
    --version) echo "bootc ${STUB_BOOTC_VERSION:?}" ;;
    "container compute-composefs-digest-from-storage --help")
        [[ ${STUB_HIDDEN:-1} == 1 ]] || { echo "unrecognized subcommand" >&2; exit 2; }
        echo "Usage: bootc container compute-composefs-digest-from-storage" ;;
    *) exit 2 ;;
esac
STUB
cat >"$pair_stub/dpkg-query" <<'STUB'
#!/bin/bash
[[ $* == "-W -f=\${Version} libostree-1-1" ]] || exit 1
printf '%s' "${STUB_OSTREE:?}"
STUB
chmod +x "$pair_stub/bootc" "$pair_stub/dpkg-query"
contract_bootc=$(jq -er '.assembly.bootc_version' "$contract")
run_pair_guard() { # bootc-version libostree-version hidden(0|1) [contract]
    PATH="$pair_stub:$PATH" SNOSI_BOOTC_PAIR_CONTRACT="${4:-$contract}" \
        STUB_BOOTC_VERSION=$1 STUB_OSTREE=$2 STUB_HIDDEN=$3 "$pair_guard"
}
run_pair_guard "$contract_bootc" "$trixie_libostree_pin" 1 >/dev/null || {
    echo "bootc-pair rejected the pinned pair" >&2
    exit 1
}
if run_pair_guard 1.17.1 "$trixie_libostree_pin" 1 >/dev/null 2>&1 &&
        [[ $contract_bootc != 1.17.1 ]]; then
    echo "bootc-pair accepted a bootc that disagrees with the contract" >&2
    exit 1
fi
if run_pair_guard "$contract_bootc" "$trixie_libostree_pin" 0 >/dev/null 2>&1; then
    echo "bootc-pair accepted a bootc without the hidden storage-digest command" >&2
    exit 1
fi
if run_pair_guard "$contract_bootc" 2026.5-frostyard202610252315~deb13 1 >/dev/null 2>&1; then
    echo "bootc-pair accepted libostree 2026.5 (ostree#3681)" >&2
    exit 1
fi
# The forky image ships the forky contract: the forky bootc passes against it,
# and the trixie bootc does not.
run_pair_guard 1.17.5 "$forky_libostree_pin" 1 "$forky_contract" >/dev/null || {
    echo "bootc-pair rejected the pinned forky pair with the forky contract" >&2
    exit 1
}
if run_pair_guard 1.17.4 "$forky_libostree_pin" 1 "$forky_contract" >/dev/null 2>&1; then
    echo "bootc-pair accepted bootc 1.17.4 with the forky contract" >&2
    exit 1
fi

# All OCI bootc profiles consume the pinned runtime and the secure fragment.
for profile in floe snow snowfield sundog; do
    grep -q '^Include=%D/shared/packages/bootc/mkosi.conf$' \
        "$root/mkosi.profiles/$profile/mkosi.conf" || {
        echo "$profile must consume the pinned bootc runtime" >&2
        exit 1
    }
    grep -q '^Include=%D/shared/bootc-secure/mkosi.conf$' \
        "$root/mkosi.profiles/$profile/mkosi.conf"
done

# The install and update harnesses must not carry private copies of these.
# Independent copies are what produced the update leg's failure: type2_only
# had drifted to accept only `efi` while bootc writes `uki`, so it could never
# pass -- while the install harness asserted the same property and passed.
# Sixth defect of that shape in this subsystem; the shared library is the fix,
# and this check is what keeps it shared.
lib="$root/test/lib/bootc-secure-assertions.sh"
[[ -f "$lib" ]] || { echo "missing $lib" >&2; exit 1; }
for harness in "$root/test/bootc-secure-install-test.sh" "$root/test/bootc-secure-update-test.sh"; do
    grep -Fq 'test/lib/bootc-secure-assertions.sh' "$harness" || {
        echo "${harness##*/} must source the shared assertions library" >&2
        exit 1
    }
    for shared in esp_cat composefs_from_cmdline type2_only signed_pcr11_token root_backing_device; do
        if grep -Eq "^${shared}\(\)" "$harness"; then
            echo "${harness##*/} redefines ${shared}; it belongs to the shared library" >&2
            exit 1
        fi
    done
done
# bootc writes `uki`; requiring `efi` alone rejects every genuine install.
grep -Fq '(uki|efi)' "$lib"

# The profile and OCI-reference grammar has one home too: the same library.
# The two profile sets are deliberate. The secure VM lanes cover floe, snow and
# snowfield; publication also accepts sundog, which publishes a secure OCI image
# but has no secure VM lane. The lane digest refs accept any hex digit, while a
# published digest is lowercase hex only.
for validator in valid_profile valid_digest_ref valid_tracking_ref \
                 valid_published_image valid_published_digest; do
    count=$(grep -Ec "^${validator}\(\)" "$lib")
    [[ $count -eq 1 ]] || {
        echo "$lib must define ${validator} exactly once (found $count)" >&2
        exit 1
    }
done

for consumer in "$root/test/bootc-secure-install-test.sh" \
                "$root/test/bootc-secure-update-test.sh" \
                "$root/test/bootc-secure-rotation-test.sh" \
                "$root/shared/bootc-secure/ci/verify-published-image.sh" \
                "$root/shared/bootc-secure/ci/promote-published-image.sh"; do
    grep -Fq 'test/lib/bootc-secure-assertions.sh' "$consumer" || {
        echo "${consumer#"$root/"} must source the shared assertions library" >&2
        exit 1
    }
    for validator in valid_profile validate_profile valid_oci_ref valid_digest_ref \
                     valid_tracking_ref valid_published_image valid_published_digest; do
        if grep -Eq "^${validator}\(\)" "$consumer"; then
            echo "${consumer#"$root/"} redefines ${validator}; it belongs to the shared library" >&2
            exit 1
        fi
    done
    # A product alternation in code means a copy of the grammar is back.
    # Comments are stripped first; the install harness prints
    # PROFILE=floe|snow|snowfield in a usage message, which has no parentheses
    # and must stay.
    if sed 's/#.*//' "$consumer" | grep -E '\(floe\|snow|frostyard/\(' >/dev/null; then
        echo "${consumer#"$root/"} carries a product alternation; use the shared validators" >&2
        sed 's/#.*//' "$consumer" | grep -nE '\(floe\|snow|frostyard/\(' >&2
        exit 1
    fi
done

# No guest command in these harnesses may reach into /boot. bootc mounts it only
# while it is using it, so every /boot path reports absent on a HEALTHY system:
# it produced "BLS entries are not Type #2-only" on one run and "no UKI at the
# composefs path" on the next, both for state that was present the whole time.
# Boot assets are read off the ESP (esp_cat) or from /usr.
#
# Comments are stripped first: the harnesses explain this at length, and that
# prose must not trip the guard. Same shape as the ssh_private_key check that
# matched its own documentation.
for harness in "$root/test/bootc-secure-install-test.sh" \
               "$root/test/bootc-secure-update-test.sh" \
               "$lib"; do
    if sed 's/#.*//' "$harness" | grep -E '(vm_ssh|scp)[^#]*/boot/' >/dev/null; then
        echo "${harness##*/} reaches into /boot in a guest command; use esp_cat" >&2
        sed 's/#.*//' "$harness" | grep -nE '(vm_ssh|scp)[^#]*/boot/' >&2
        exit 1
    fi
done

echo "Bootc secure static validation passed"
