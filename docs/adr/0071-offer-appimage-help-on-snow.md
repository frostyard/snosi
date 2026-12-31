# 0071 — Offer AppImage help on Snow

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Stock Snow and Snowfield have no dedicated AppImage opener. Debian's
`gnome-session-common` sets Disk Image Mounter as the default for ISO and
raw disk images in `/usr/share/applications/gnome-mimeapps.list`. Without
an exact handler, GIO reaches those defaults for type-1 and type-2
AppImages, respectively.

## Decision

Snow and Snowfield ship the “How to get apps on Snow” window. A user
session generator appends a directory to `XDG_DATA_DIRS`. Its
`applications/mimeapps.list` adds the window for the two exact AppImage
MIME types without setting any default. The window ignores the file, opens
Bazaar only on request, and points to Snow Manager for optional system features.

## Consequences

GIO considers exact types before their parents. In the stock GIO fixture,
both AppImage types go from Disk Image Mounter to help, while regular ISOs
still use Disk Image Mounter. Earlier exact associations and saved choices
still win. Gear Lever registers only the type-2 AppImage MIME type, so
installing it leaves type 1 on help. The window handles desktop file opens;
it does not intercept execution.

## Alternatives considered

- **Set a system default:** this would override an installed exact-type
  handler when the user has not saved a choice.
- **Put help in Snow Manager:** shipping the association and window together
  avoids a dependency on a particular version of Snow Manager.

## References

- Shapes: [Default applications](../design/overview.md#default-applications)
- [Get software](https://frostyard.org/docs/get-software/)
