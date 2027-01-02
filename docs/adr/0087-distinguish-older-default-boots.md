# 0087 — Distinguish older default boots

- **Status:** Proposed
- **Date:** 2027-01-02

## Context

[ADR-0029](0029-snosi-health-records-problems.md) records an older boot when
bootc's rollback deployment is newer than the running deployment. On Snow,
`bootc rollback` puts the chosen deployment first. In a systemd-boot
fallback observed on Snow, the failed deployment remained first. Bootc
1.17.7 [compares the first BLS entry with the running deployment](https://github.com/bootc-dev/bootc/blob/v1.17.7/crates/lib/src/bootc_composefs/status.rs#L1234-L1244);
this is not a record of who asked for a boot.

## Decision

Skip new `booted_older_image` observations when the boot-order flag is
explicitly `false`. `snosi-deployments` saves its boot-time sample separately
from the mutable deployment snapshot. The collector uses that sample, or
live status if the sample is missing, then keeps the flag by kernel boot ID.
Unknown flags keep the version-only check.

## Consequences

- An older default reached by editing the BLS order is treated like one
  reached by Go back. The flag cannot distinguish a fallback if the older
  entry stayed first. A change before the first sample can affect the
  decision.
- Booting a deployment made before the fix runs its old collector. Existing
  records are not reclassified: an aggregate can mix requested and
  unrequested boots without evidence to separate them.

## Alternatives considered

- **Use only live status.** It can change when selecting the next boot while
  the current boot is still running.
- **Remember the version pair as intent.** An earlier request is not proof
  that a later fallback to the same version was requested.

## References

- Amends: [ADR-0029](0029-snosi-health-records-problems.md)
- Shapes: [Problem records](../integration-contracts.md#older-system-starts)
