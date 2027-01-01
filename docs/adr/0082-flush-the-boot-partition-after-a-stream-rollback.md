# 0082 — Flush the boot partition after a stream rollback

- **Status:** Proposed
- **Date:** 2027-01-01

## Context

`snosi-stream` can select the previous deployment with `bootc rollback`.
On encrypted installs, bootc can write the EFI System Partition (ESP) from a
private mount that is gone by the time the command exits. A flush of `/boot`
then need not reach the ESP. See [updex ADR-0030](https://github.com/frostyard/updex/blob/v2.8.2/docs/adr/0030-flush-the-booted-esp-after-rollback.md)
([updex#607](https://github.com/frostyard/updex/pull/607), 2026-12-31).

## Decision

Under the existing stager lock, after `bootc rollback` succeeds, run a full
`sync`, then `sync -- /dev/disk/by-partuuid/<uuid>`. Read the UUID from
`LoaderDevicePartUUID` and require the link to name a block device. GNU
coreutils `sync` with an operand and no `-f` calls `fsync` on the open device.
Report completion or honor `--reboot` only after full sync and, if a device
was identified, its successful flush.

## Consequences

- If the device cannot be identified, warn that the device flush was skipped
  and continue; do not guess a device or require a mount at `/boot`.
- If a sync command fails, report that rollback is set but may not survive a
  power cut, advise a normal restart, and exit 1 without rebooting.
- This amends ADR-0072 for `snosi-stream` only. The switch branch, shutdown
  hook and hand-run `bootc rollback` do not change. Stub tests check order
  and failures, not power-cut survival.

## Alternatives considered

- **Only full `sync`:** it does not request a final device cache flush after
  system-wide writeback.
- **Flush the `/boot` directory:** it may not be on the ESP used by bootc.

## References

- Shapes: [installing](../installing.md#try-the-next-debian-release-forky),
  [testing](../design/testing.md).
- Builds on: [ADR-0042](0042-switch-the-bootc-stream-with-snosi-stream.md),
  [ADR-0072](0072-flush-bootc-deployment-writes.md).
