# 0072 — Flush bootc deployment writes

- **Status:** Accepted
- **Date:** 2026-12-31
- **Later update:** [ADR-0082](0082-flush-the-boot-partition-after-a-stream-rollback.md)
  adds a flush to `snosi-stream` rollback only; the shutdown hook and manual
  `bootc rollback` are unchanged.

## Context

Shutdown finalization writes the new deployment's merged `/etc` and changes
boot menu data on the FAT EFI System Partition (ESP). Unexpected power loss
can leave the machine unbootable or leave the updated
deployment without its merged settings if those writes are not durable.

## Decision

Snow, Snowfield, Floe and Sundog on Trixie and Forky inherit
`bootc-finalize-staged.service.d/10-durable.conf` from base. Two ordered
`ExecStopPost=` commands sync the filesystems containing `/boot` and
`/sysroot`, then fsync the `/boot` directory. They also run after a finalize
error: bootc may already have written to disk. The stop hooks use
`timeout --signal=KILL 60` for each sync, `KillMode=process`, and systemd's
`-` prefix so the sync exit status does not mark the unit failed. The image
finalizer rejects a build without the drop-in.

## Consequences

- The shutdown hook syncs `/sysroot` sooner to reduce the risk of a new
  deployment booting without its merged `/etc`. It narrows the window for
  boot menu loss when the ESP is mounted at `/boot`. With bootc 1.17.5, an
  encrypted install may have no `/boot` automount
  ([bootc PR 2651](https://github.com/bootc-dev/bootc/pull/2651)). The hook
  does not mount the ESP or flush it when `/boot` is only a directory. It
  does not treat the `/sysroot` sync as an ESP cache flush, even if the two
  partitions share a disk.
- Power loss during bootc's writes or before the flush completes can still
  leave the machine unbootable. The reported flush time of about 0.2 s is an
  observation from prior testing, not a bound.
- The shutdown hook is best effort. A flush can fail; a blocked disk can
  still delay shutdown.
- `snosi-stream` and hand-run `bootc rollback` don't flush the boot partition
  themselves.

## Alternatives considered

- **Only use `sync --file-system`:** this writes pending filesystem data but
  does not request the FAT device cache flush that directory fsync requests.
- **Only flush on success:** a nonzero bootc exit does not establish that
  `/boot` is unchanged.

## References

- Shapes: [build pipeline](../design/build-pipeline.md#runtime-update-and-policy),
  [testing](../design/testing.md)
