# 0052 — Start the graphical installer by default

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

The ordinary graphical entry is already first in the ISO boot menu, but
an untouched menu selects the console entry after five seconds. Someone
expecting a graphical installer has only those five seconds to switch.

## Decision

Keep the ordinary graphical entry first and make it the timed GRUB
default. Keep the five-second menu and the console and speech hotkeys.
This amends the default-entry choice in ADR-0022, not the boot targets.
The live system still selects the console when booted without a
`systemd.unit=` override.

## Consequences

An unattended menu on a machine with a working display starts firn-gui.
The serial TUI and the graphical session’s fallback to the local TUI are
unchanged. The candidate ISO boot test checks the graphical timeout path
and selects the console explicitly.

## Alternatives considered

- **Leave the console as the default and increase the timeout:** this still
  requires a keypress to get the ordinary graphical installer.

## References

- Shapes: [installer guide](../installing.md#install-with-firn),
  [live installer README](../../shared/firn-installer/README.md),
  [testing](../design/testing.md)
- Builds on: [ADR-0022](0022-installer-graphical-and-console-boot-entries.md)
