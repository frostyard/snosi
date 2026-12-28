# Public keys for the Firn ISO and secure bootc images

This directory keeps its historical name. Native A/B images and
`snosi-install` were retired in [ADR-0018](../../../docs/adr/0018-remove-native-ab-and-nbc-lanes.md).

## ISO index key

`import-pubring.gpg` contains the public OpenPGP key for verifying the
detached signature on the Firn ISO index at `isos/native/v1/`. Its fingerprint
is `F37282A35CB6BDFEBFC8FE775A2EAC5C8216FD68`. The promotion scripts, ISO
download instructions and lab checks use this keyring. The ISO also carries
a copy at `/usr/lib/snosi/os-update-pubring.gpg`. It is separate from the
[systemd sysext trust store](../../sysext/keys/README.md) on bootc hosts.

The private key stays offline except for use by the protected
`native-promotion` job as `NATIVE_UPDATE_SIGNING_KEY`. Do not commit it or
upload it as an artifact. Plan any rotation around ISO index verifiers:
distribute a keyring with both public keys to those verifiers before signing
with the incoming key, and check the served signed index before retiring the
outgoing key. Do not rebuild native A/B profiles.

## Secure Boot and TPM identities

`mok-2026.crt` is the public Secure Boot certificate for the Snosi MOK
(`CN=snosi Secure Boot 2026, O=frostyard`). Secure bootc images and the Firn
ISO carry it at `/usr/lib/snosi/mok.crt`; Firn reads the certificate from
the verified target image to set up enrollment. A MOK change affects
enrollment on installed hosts and is not an ISO-index key change.

`pcr-signing-2026.pub` is the public PCR signing key installed in secure
bootc images as `/usr/lib/snosi/pcr-signing.pub`. The corresponding private
keys belong only in the protected signer; never commit them.
See [Secure Boot operations](../../../docs/bootc-secure-operations.md).
