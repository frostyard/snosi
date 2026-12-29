# 0057 — Do not infer composefs from kernel warnings

- **Status:** Proposed
- **Date:** 2026-12-29

## Context

[ADR-0029](0029-snosi-health-records-problems.md) grouped EROFS and
OverlayFS verity diagnostics under `composefs`. A Forky Snow host then
reported an interrupted EROFS read (`-EINTR`, `-4`) on `loop14p1` as a
system-image integrity error. Snow's bootc composefs uses a detached,
file-backed EROFS layer, not that loop device. An OverlayFS digest warning
names a file but not its mount.

## Decision

Amend ADR-0029's `integrity_error` classification. Keep the warning-or-worse
threshold and the existing EROFS keyword match (`corrupt`, `error`, `fail`
or `invalid`). Skip matching read diagnostics that carry an exact `EINTR`
or `ERESTART*` errno. Record the remaining EROFS matches and recognized
OverlayFS digest and verity diagnostics as `other`. Keep the fs-verity
and dm-verity classifications. The collector emits no new `composefs`
records; schema v1 still accepts the value for existing records.

On collection, remove an old `composefs` record only when it has one
occurrence, its count bucket is `1`, and its sole saved message is an
interrupted EROFS read. Leave inconclusive history to normal expiration.

## Consequences

The reported false record clears on the first successful collection after
update, even across a reboot. Records do not claim that files differ from
the signed image; local details preserve the kernel text. As before, an
EROFS diagnostic such as `unsupported i_format` that lacks a matching
keyword is not recorded. Verification and enforcement are unchanged.

## Alternatives considered

- **Attribute by the driver name or device ID:** neither identifies the
  running system tree in these diagnostics.
- **Replace the keyword filter with a list of known messages:** that can
  add false records and lose messages the existing filter counts.

## References

- Amends: [ADR-0029](0029-snosi-health-records-problems.md) (`integrity_error` only).
- Shapes: [kernel storage and verification records](../integration-contracts.md#kernel-storage-and-verification-records).
