# 0044 — Retire unused server sysexts

- **Status:** Accepted
- **Date:** 2026-12-24
- **Follow-up:** [ADR-0053](0053-stop-distributing-the-notesd-sysext.md) retires notesd separately.

## Context

No one relies on the Lodge, Porter or server-mail add-ons distributed by
Snosi. Hosted Frostnotes sync still uses Lodge, separately from these
Snosi add-ons. Frostmail on the desktop is a separate Flatpak.

## Decision

Stop building `lodge`, `porterd` and `maild` on both Debian suites. Remove
their pins, release polling, and feature and transfer definitions from the
base used by all products. Retain `notesd`, including its pin, attestation
checks, accounts guard, preset, and `frostnotes-lodge.socket`.

## Consequences

Fresh installations do not offer the retired add-ons. Upgrading does not
uninstall linked extensions, delete data or configuration, or withdraw
old releases. Updex no longer sees the retired features from the base
image; a compatible local extension can still merge without receiving
updates. An old-suite extension cannot merge on a new suite, and there is
no transfer to relink it. See the [installed behavior](../design/sysexts.md#retired-server-add-ons).

## Alternatives considered

- **Remove installed extensions on update:** not needed to stop distribution;
  would change local state and could stop existing services.
- **Retire notesd too:** would change the still-used Notes sync path.

## References

- Shapes: [sysext design](../design/sysexts.md#retired-server-add-ons)
- Retains: [ADR-0024](0024-verify-attestations-of-first-party-sysext-debs.md)
  (attestation checks) and [ADR-0035](0035-lodge-app-sysexts-declare-user-lodge.md)
  (account contract)
