# 0059 — Keep local package history and staged notes

- **Status:** Accepted
- **Date:** 2026-12-29

## Context

[ADR-0014](0014-update-status-pkg-diff.md) binds the waiting package list to
its staged image, but users without root cannot read the backing directory.
It disappears at reboot. Snow now ships release notes in each image
([ADR-0057](0057-ship-whats-new-with-snow.md)); ChairLift needs local data to
show what will change at restart and what actually changed on this computer.

## Decision

Snosi owns this contract. Make the staged sidecar readable to ordinary users
and keep the optional notes from the same image extraction beside the package
list. Publish them together under the existing digest and atomic symlink
rules. Missing notes or a failure to keep them must not fail an update. Do
not change the verification, staging or package-list capture requirements.

On Snow and Snowfield, a boot service saves the running image's frozen package
list under `/var/lib`, with the time this computer first booted that image
since the last recorded image. Keep the last ten snapshots in boot order,
including rollbacks and suite changes, but not repeated boots of the same
image in a row. No package queries, network requests or user data are needed.

## Consequences

- ChairLift can read local notes and package lists without an elevation prompt.
  Files are root-owned and are not an authorization or verification input.
- The stager comes from the currently running image. The first update from an
  old stager will not expose waiting notes. A manual stage or a stream switch
  can lack a sidecar until the new stager next checks the staged image.
- History starts when the service first runs. Rollback to an image without it
  leaves history intact but cannot record that boot. The running inventory is
  still read from the running image, not inferred from the newest snapshot.

## Alternatives considered

- **Persist the staged list on every update check:** staging does not prove
  that the computer ever booted that image.
- **Ask the reader to mount other deployments or elevate:** unnecessary for
  this read-only UI; the stager already extracts the data it can publish.

## References

- Amends: [ADR-0014](0014-update-status-pkg-diff.md) (consumer, readability and
  post-reboot history; the existing CLI behavior is unchanged).
- Builds on: [ADR-0057](0057-ship-whats-new-with-snow.md).
- Shapes: [Snow What's new files](../integration-contracts.md#snow-whats-new-files)
  and [Snow What's new builds](../design/ci-cd.md#snow-whats-new).
