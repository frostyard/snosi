#!/bin/sh
# /usr/bin/cosign on the installer ISO. Firn runs `cosign verify --key KEY REF`
# with no format flag, so add it here; a later flag from the caller still wins.
set -eu
if [ "${1:-}" = verify ]; then
    shift
    # --new-bundle-format=false: else Cosign 3 refuses a digest that has a certificate-signed provenance referrer.
    set -- verify --new-bundle-format=false "$@"
fi
exec /usr/libexec/snosi/cosign "$@"
