# 0085 — Create Remote Desktop state before startup

- **Status:** Proposed
- **Date:** 2027-01-02

## Context

The system `gnome-remote-desktop` and `gnome-remote-desktop-configuration`
units can start concurrently. In the file credential backend, they both
check for the data directory and then try to create it. In the desk 1273 VM
research (Snow builds `20270101201350` and `20270101203021`, Debian packages
48.1-4 and 51.1-1), a loser that got `File exists` aborted and had to restart.
Debian's own tmpfiles rule creates
the service account's home, not the three directories beneath it.

## Decision

Ship `gnome-remote-desktop-state.conf` in the shared Snow system tmpfiles
tree. On Trixie and Forky, Snow and Snowfield use it to create `.local`,
`.local/share` and `.local/share/gnome-remote-desktop` under
`/var/lib/gnome-remote-desktop` before the units start. All three use mode
`0700`, owned by `gnome-remote-desktop:gnome-remote-desktop`, like the home.

## Consequences

Only the directories are managed, with no age-based cleanup. No credential
file, system unit, TPM policy or failure report is changed. mkosi applies
tmpfiles before the `/var` inventory, which classifies the empty leaf as
`tmpfiles` rather than classifying its now-nonempty parent as `discard`.
Revisit the downstream rule once Debian ships an upstream race fix.

## Alternatives considered

- **Hide the crash:** This would also hide real failures.
- **Order the two units:** This would change the upstream units and delay
  one service instead of ensuring the shared path already exists.

## References

- Shapes: [testing](../design/testing.md).
- Builds on: [ADR-0001](0001-var-factory-state-outcome-maps.md).
