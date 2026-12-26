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

`preset-reconcile` uses `systemctl --preset-mode=enable-only preset` for new
unit names, keyed by system or global user scope. It keeps all names it has
seen in `/var/lib/snosi/enablement-units.seen`. Masks are honored. Top-level
manifest aliases are not separate preset targets: the real unit's preset
creates its aliases. Keep the previous manifest snapshot separately and
continue reporting removed links without deleting them.

On the first upgrade with a snapshot but no history, treat names in either
the previous snapshot or the last removal report as known. Preset new units
absent from both. Without a snapshot, the full first-boot or migration
presets have already run, so reconciliation only seeds history. Commit
history and advance the snapshot only after the required presets succeed.

## Consequences

- An upgrade does not recreate links for a known unit that the administrator
  disabled, even if the unit returns after an absence. A newly shipped unit
  can be enabled on the first upgrade as well as later upgrades. Links
  created by reconciliation take effect on the next boot.
- During the transition from legacy state, a previously disabled unit that
  disappeared before both surviving records looks new and can be preset
  again. A mask is the durable opt-out even when no history exists.
- A failed or interrupted preset leaves the delta eligible for retry. If some
  links were already created before the failure, the retry can reapply those
  presets too; use a mask to opt out while reconciliation is pending.
- ADR-0002's build-time stripping, first-boot presets, and no-auto-disable
  decision remain in force. Only the upgrade selection rule changes.

## Alternatives considered

- **Diff links against the previous manifest:** a new link can re-enable a
  previously disabled unit.
- **Seed history without applying presets on the first upgrade:** units first
  shipped on that upgrade would never be enabled automatically.
- **Record names before applying presets:** a failed preset would never be
  retried, silently losing new enablement.

## References

- Amends: [ADR-0002](0002-ship-no-enablement-symlinks-in-etc.md)
- Shapes: [build pipeline](../design/build-pipeline.md#runtime-update-and-policy),
  [automatic sysext updates](../design/sysexts.md#automatic-sysext-updates-updex-update-timer)
- Guarded by: [`test/preset-reconcile-test.sh`](../../test/preset-reconcile-test.sh)
