# 0046 — Preset new unit names on upgrade, not new links

- **Status:** Accepted
- **Date:** 2026-12-26

## Context

[ADR-0002](0002-ship-no-enablement-symlinks-in-etc.md) keeps enablement links
out of image `/etc` and diffs their manifest on upgrade. A new link does not
necessarily mean a new unit: a unit can gain a `WantedBy=` target, move to a
different target, or return after several releases. Presetting it again can
undo an administrator's `systemctl disable`. The previous manifest and the
last removal report do not retain all earlier unit names.

## Decision

`preset-reconcile` uses `systemctl --preset-mode=enable-only preset` for
unhandled unit names, keyed by system or global user scope. It keeps handled
names in `/etc/snosi/preset-reconcile/enablement-units.seen` and skips
units that `systemctl is-enabled` reports as `masked` or `masked-runtime`.
Top-level manifest aliases are not separate preset targets: the real unit's
preset creates its aliases. Keep `enablement-manifest.applied` and
`preset-removals` alongside the history. The drift report reads the removal
list from this deployment without deleting any enablement links.

Do not ship these records in the image. bootc's `/etc` merge carries them
and the local enablement links forward from the booted deployment. Rollback
selects the older deployment's `/etc` as it was left; it does not merge in
links or records from the newer boot.

If there is no deployment-local snapshot, use the legacy snapshot and last
removal report from `/var/lib/snosi` as a read-only baseline when present.
Treat names in either record as known, then preset new names and write
state only to `/etc`. Without either snapshot, assume the initialization
marker reflects full first-boot or migration presets and seed the history.
Warn on individual preset failures and continue. Save handled names and
advance the manifest snapshot and removal report even when a preset fails.

## Consequences

- A known unit is not directly preset again just because it gains a link,
  changes targets, or returns after an absence. A new unit's `Also=` can
  still enable a known unit that the administrator disabled. A newly shipped
  unit can be enabled on the first upgrade as well as later upgrades. Links
  created by reconciliation take effect on the next boot.
- If N+1 first enables a unit, rolling back to N and upgrading to N+2 can
  enable it again: the update starts with N's links and history, not N+1's.
  Likewise, a disable made only in N+1 does not carry back to N.
- The legacy records are shared across deployments; the first import cannot
  recover deployment-specific history if they already drifted out of sync
  with the links. A previously disabled unit that disappeared before both
  surviving records looks new and can be preset again unless masked.
- A failed target remains eligible for retry while it is in the current
  manifest, even if that preset created some links before failing. Successful
  targets are not directly preset again once their history is saved.
- ADR-0002's build-time stripping, first-boot presets, and no-auto-disable
  decision remain in force. Only upgrade reconciliation changes.

## Alternatives considered

- **Diff links against the previous manifest:** a new link can re-enable a
  previously disabled unit.
- **Seed history without applying presets on the first upgrade:** units first
  shipped on that upgrade would never be enabled automatically.
- **Record names before applying presets:** a failed preset would never be
  retried, silently losing new enablement.
- **Keep reconciliation records in `/var`:** a later deployment can mark
  a unit handled even though the rollback deployment never got its links.

## References

- Amends: [ADR-0002](0002-ship-no-enablement-symlinks-in-etc.md)
- Shapes: [build pipeline](../design/build-pipeline.md#runtime-update-and-policy),
  [automatic sysext updates](../design/sysexts.md#automatic-sysext-updates-updex-update-timer)
- bootc semantics: [upgrade merge](https://github.com/bootc-dev/bootc/blob/v1.17.5/docs/src/bootc-filesystem.7.md#etc),
  [rollback](https://github.com/bootc-dev/bootc/blob/v1.17.5/docs/src/man/bootc-rollback.8.md#note-on-rollbacks-and-the-etc-directory)
- Guarded by: [`test/preset-reconcile-test.sh`](../../test/preset-reconcile-test.sh)
