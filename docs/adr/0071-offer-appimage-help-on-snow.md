# 0071 — Offer AppImage help on Snow

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Snow has no dedicated AppImage opener on a stock installation. File Roller,
a core Flatpak, registers the ISO image parent of the type-1
AppImage MIME type. Gear Lever, if installed, registers the exact type-2
AppImage MIME type.

## Decision

Snow and Snowfield ship the “How to get apps on Snow” window. A user
session generator appends a directory to `XDG_DATA_DIRS`. Its
`applications/mimeapps.list` adds the window for the two exact AppImage
MIME types without setting any default. The window ignores the file, opens
Bazaar only on request, and points to Snow Manager for optional system features.

## Consequences

GIO considers exact types before their parents. In the stock GIO fixture,
help opens for type 1 instead of File Roller and also opens for type 2.
Regular ISO images still use File Roller. Earlier exact associations, such
as Gear Lever for type 2, and saved choices for either AppImage type win.
The window handles desktop file opens; it does not intercept execution.

## Alternatives considered

- **Set a system default:** this would override an installed exact-type
  handler when the user has not saved a choice.
- **Put help in Snow Manager:** shipping the association and window together
  avoids a dependency on a particular version of Snow Manager.

## References

- Shapes: [Default applications](../design/overview.md#default-applications)
- [Get software](https://frostyard.org/docs/get-software/)
