# 0059 — Ship nsl in Snow and Snowfield

- **Status:** Accepted
- **Date:** 2026-12-29

## Context

Snow and Snowfield already ship the VM runtime (QEMU, OVMF and virtiofsd).
Forky's Terminal (Igloo) can open nsl machines, but the image does not provide
nsl. The Homebrew cask installs the CLI without declaring Debian host
dependencies. When Debian moved `sg` and `newgrp` to `util-linux-extra` in
Forky, nsl could not use the existing `kvm` group membership on those images.

## Decision

Select `frostyard-nsl` from the existing Frostyard build-time APT source in
Snow and Snowfield on Trixie and Forky, starting with 0.16.0. It updates with
the image. Do not add it to base, Sundog, Floe or the installer. Keep the
Homebrew cask available; do not change PATH or remove a cask on upgrade.

Users with Homebrew nsl run `/usr/bin/nsl migrate-to-system` before removing
the cask. The handoff runs as the affected user, stops the VMs and helpers,
and rewrites matching menu entries, not machine state. Leave access to KVM
and vsock under the existing system policy.

## Consequences

- APT checks the package's host dependencies at build time, including the
  suite-specific alternatives for the group tools. The CLI is present even
  without Homebrew, and no APT source is added to the deployed image.
- The first amd64 deb is 7,622,614 bytes to download during the build and
  reports 19,916 KiB installed. This is not the compressed OCI image delta.
- Homebrew can still shadow the system copy. There is no automatic handoff.
  An older deployment without `/usr/bin/nsl` needs the Homebrew cask and
  refreshed launchers to use nsl again. Verify that the older CLI can open
  a newer machine or refuses safely before marking the change ready.

## Alternatives considered

- **Keep only the Homebrew cask:** leaves Igloo without a CLI on a fresh
  system and leaves Debian dependency tracking to users.
- **Ship it in the common base:** adds nsl to products outside the Snow and
  Snowfield desktop rollout.
- **Remove the cask automatically:** could break existing launchers or VMs
  and override the user's choice of install method.

## References

- Shapes: [Linux machines with nsl](../design/overview.md#linux-machines-with-nsl).
- Builds on: [ADR-0056](0056-use-igloo-on-forky-snow.md), nsl's
  [Homebrew publication](https://github.com/frostyard/nsl/blob/v0.16.0/docs/adr/0020-homebrew-tap-publication.md)
  and [Debian package](https://github.com/frostyard/nsl/blob/v0.16.0/docs/adr/0027-publish-the-nsl-deb.md)
  decisions.
