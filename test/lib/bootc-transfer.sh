#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Give the managed entry points real config files, but no access to the
# production cache and lock. Podman and bootc are PATH stubs in these tests.
bootc_transfer_fixture() {
    local dir=$1
    local fixture=$dir/transfer-fixture
    local configs=${BASH_SOURCE[0]%/*}/../../mkosi.images/base/mkosi.extra/usr/lib/snosi/containers
    mkdir -p -- "$fixture/config"
    sed -e "s|/var/lib/snosi-bootc-transfer|$fixture/state|g" \
        -e "s|/run/snosi-bootc-transfer|$fixture/runtime|g" \
        "$configs/bootc-transfer-storage.conf" >"$fixture/config/bootc-transfer-storage.conf"
    sed -e "s|/var/lib/snosi-bootc-transfer|$fixture/state|g" \
        -e "s|/run/snosi-bootc-transfer|$fixture/runtime|g" \
        "$configs/bootc-transfer.conf" >"$fixture/config/bootc-transfer.conf"
    # Don't let an installed skopeo access the registry during fake pulls.
    if [[ -d ${dir%/*}/bin && ! -e ${dir%/*}/bin/skopeo ]]; then
        cat >"${dir%/*}/bin/skopeo" <<'STUB'
#!/bin/bash
[[ -n ${REMOTE_MANIFEST:-} && $* == 'inspect --raw docker://ghcr.io/frostyard/snow:latest' ]] || exit 1
printf '%s' "$REMOTE_MANIFEST"
STUB
        chmod +x "${dir%/*}/bin/skopeo"
    fi
}
