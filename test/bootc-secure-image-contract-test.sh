#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Schema-1 image contract consumed by Firn and Snosi secure assembly.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
contract="$root/shared/bootc-secure/tree/usr/lib/snosi/bootc-secure.json"

python3 - "$contract" <<'PY'
import json
import sys

with open(sys.argv[1]) as f:
    contract = json.load(f)

bootc_version = contract["assembly"]["bootc_version"]
assert contract["schema"] == 1
assert contract["encrypted_root_mapper"] == "root"
assert contract["installer"] == {
    "minimum_versions": {
        "bootc": bootc_version,
        "cosign": "2.6.1",
        "systemd": "261.1-3",
    },
    "minimum_capacities": {
        "esp_bytes": 1073741824,
        "target_disk_bytes": 32212254720,
    },
    "oci": {
        "capability_label": "io.snosi.bootc.secureboot-capable",
        "capability_value": "true",
        "policy": "/usr/lib/snosi/containers/bootc-policy.json",
        "signed_identity": "matchRepository",
    },
    "storage": {
        "esp_partition_type": "c12a7328-f81f-11d2-ba4b-00a0c93ec93b",
        "root_partition_type": "4f68bce3-e8cd-4db1-96e7-fbcaf984b709",
        "root_filesystem": "btrfs",
    },
    "bootc_install": {
        "composefs_backend": True,
        "bootloader": "systemd",
        "root_mount_spec": "",
        "type": "uki-type-2",
        "forbid_kargs": True,
    },
    "secure_boot": {
        "shim": "debian",
        "second_stage": "mok-signed-systemd-boot",
        "mok_manager": "MokManager",
    },
    "tpm": {
        "pcr_public_key": "/usr/lib/snosi/pcr-signing.pub",
        "pcr_public_key_source": "installed-uki-pcrpkey",
        "pcrs": "",
        "public_key_pcrs": "11",
        "pcrlock": "",
        "device": "auto",
        "unlock_key_file_required": True,
        "recovery_passphrase_required": True,
    },
}
PY

# The contract unlocks with the signed PCR 11 policy and no pcrlock policy. No
# preset names systemd-pcrlock-make-policy.service, so systemd would enable it,
# and it can fail at every boot after a move between trixie and forky.
mask="$root/shared/bootc-secure/tree/usr/lib/systemd/system/systemd-pcrlock-make-policy.service"
[[ -L $mask && $(readlink "$mask") == /dev/null ]] || {
    echo "bootc secure tree must mask systemd-pcrlock-make-policy.service with a /dev/null symlink" >&2
    exit 1
}

echo "Bootc secure image contract validation passed"
