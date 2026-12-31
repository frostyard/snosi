# 0072 — Offer download help for Debian packages and Windows programs

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Snow and Snowfield include File Roller. Debian's `gnome-session-common`
prioritizes it for Debian packages when GNOME Software is absent, and on
Forky also sets it for Windows executables. Sending either download to an
archive app does not explain where to get Snow apps. Bottles can ask where
to run an `.exe`; Wine's Flathub desktop launcher runs it on open instead.

## Decision

Set `application/vnd.debian.binary-package` and `application/x-msdownload`
in Snow's `/etc/xdg/gnome-mimeapps.list`, ahead of Debian's
`/usr/share/applications/gnome-mimeapps.list`. GIO normalizes Debian's
`application/x-deb` and `application/x-ms-dos-executable` aliases to those
types. Set the Windows default on the parent only; leave PE and DOS subtype
defaults alone. Keep File Roller's associations and do not write user choices.

`org.frostyard.Snow.AppDownload.desktop` runs a separate, unprivileged opener.
For `.deb` it tries the first exact-type handler in GIO association order,
skipping itself and File Roller. For a Windows `.exe` it forwards only to
Bottles (`com.usebottles.bottles.desktop`), not to Wine or another runner.
If no eligible app is available, the opener starts the shared help window
without the file. Other extensions sharing the Windows MIME types (such as
`.dll`) use ordinary association order, excluding the opener itself. GIO
launches the desktop entries with their normal URI and Flatpak file forwarding.

## Consequences

File Roller and Wine remain available in Open With. An explicit Open With
choice or saved user default bypasses Snow's opener. Other archive and `.msi`
associations, AppImage routing, and APT are unchanged. The help window never
installs or runs a file. Bottles 67.13 presents its bottle picker for an
ordinary file open once its components are set up; it does not start the
program until selection and its sandbox guard allow the launch. Without the
required components, Bottles activates its main UI instead. This is read
from the Bottles source, not a VM result.

## Alternatives considered

- **Use a fallback association or a late XDG data default:** File Roller
  registers for both types, and Debian's higher-priority GNOME defaults
  would still take precedence where set.
- **Forward EXEs to any installed handler:** opening a file is not consent
  to execute it; handing it to Wine starts it without a picker.
- **Default the exact Windows subtypes:** this could take a file away from an
  installed app or saved preference on the parent, including Bottles.
- **Remove File Roller's MIME claims:** that would also remove the ability to
  select it from Open With without adding a separate association.

## References

- Shapes: [Default applications](../design/overview.md#default-applications),
  [VM checks](../design/testing.md#snow-app-downloads)
- Builds on: [ADR-0071](0071-offer-appimage-help-on-snow.md)
- Bottles 67.13: [desktop entry](https://github.com/bottlesdevs/Bottles/blob/67.13/data/com.usebottles.bottles.desktop.in.in),
  [file open](https://github.com/bottlesdevs/Bottles/blob/67.13/bottles/frontend/main.py),
  [bottle picker](https://github.com/bottlesdevs/Bottles/blob/67.13/bottles/frontend/windows/bottlepicker.py)
- Flathub Wine: [manifest](https://github.com/flathub/org.winehq.Wine/blob/master/org.winehq.Wine.yml),
  [Wine 11.0 desktop entry](https://github.com/wine-mirror/wine/blob/wine-11.0/loader/wine.desktop)
