# 0080 — Leave SSH off on new Snow installs

- **Status:** Accepted
- **Date:** 2026-12-31

## Context

Snow inherited Debian's SSH service and socket defaults, even when nobody
asked to use SSH. Firn can provision root and user public keys at install;
those installations may depend on SSH for their first sign-in.

## Decision

Disable `ssh.service` and `ssh.socket` in Snow and Snowfield's system
presets, not with masks or changes to sshd configuration. Sundog is the
Plasma workstation, not a Snow variant; it and the Floe server retain their
preset policy. Do not change the installer environment.

On true first boot, Snow checks the stateroot paths used by Firn: the root
key file in `/var/roothome` and the key file in `/var/home` for each
Firn-created account identified by its tmpfiles rule. A non-empty file is
the opt-in to enable and start `ssh.service`. This uses the layout in
[Firn v0.15.2](https://github.com/frostyard/firn/blob/v0.15.2/internal/sysconfig/user.go),
without requiring new installer metadata.

## Consequences

The SSH opt-in creates deployment-local enablement via the same service that
Settings controls; it does not apply on ordinary reboot or upgrade. SSH service
and socket enablement are absent from the new Snow manifest. Reconciliation
therefore has no direct SSH listener target, including when it imports legacy
records. Keep the existing rollback semantics: an older deployment uses its
own `/etc`, not changes made only in a newer deployment.

The pre-preset migration is an exception to the usual upgrade path. Its
`preset-all` uses a temporary empty preset in `/run` to shadow just the new
Snow SSH file, so the migration uses the same policy for SSH as before.

## Alternatives considered

- **Write an enabling preset from Firn:** would require a new installer and
  leave older media unable to request SSH on the new image.
- **Disable sshd with a mask:** would also block administrator enablement.

## References

- Shapes: [build pipeline](../design/build-pipeline.md#snow-ssh-enablement),
  [testing](../design/testing.md#snow-ssh-default)
- Builds on: [ADR-0002](0002-ship-no-enablement-symlinks-in-etc.md),
- Uses a first-boot, create-only exception under [ADR-0003](0003-runtime-etc-mutation-ban.md).
  [ADR-0046](0046-preset-new-unit-names-on-upgrade.md)
