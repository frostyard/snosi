# 0072 — Offer download help for Debian packages and Windows programs

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Snow and Snowfield include File Roller, whose MIME associations cover Debian
packages and Windows executables. Sending either download to an archive app
does not explain where to get Snow apps. Bottles also registers for Windows
executables, without requiring the user to set a default.

## Decision

Add GNOME defaults for `application/vnd.debian.binary-package` and
`application/x-msdownload` in the same late XDG data directory as the AppImage
help. Set the Windows default on the parent MIME type only: exact PE and DOS
handlers and earlier defaults still take precedence in GIO. Do not remove
File Roller's associations.

`org.frostyard.Snow.AppDownload.desktop` runs a separate, unprivileged opener.
For a Debian package or a Windows `.exe`, it passes the file to the first
installed handler in GIO association order, excluding itself, File Roller and
handlers that match only generic ancestor types. It uses GIO desktop launching
so URI handling and Flatpak file forwarding stay with the selected desktop
entry. With no suitable handler it starts the shared help window without the
file. Other extensions sharing the Windows MIME types (such as `.dll`) keep
ordinary association order, including File Roller.

## Consequences

File Roller remains available in Open With, and user defaults and a one-time
Open With choice do not go through the new opener. Other archive and `.msi`
associations, AppImage routing, and APT are not changed. The window itself
never installs or runs a file; an installed handler still controls what happens
when it receives one. Bottles 67.13 presents its bottle picker for an ordinary
file open once its components are set up; it does not start the program until
selection and its sandbox guard allow the launch. Without the required
components, Bottles activates its main UI instead. This is read from the
Bottles source, not a VM result.

## Alternatives considered

- **Add a fallback association only:** File Roller already registers for both
  types and would still take them.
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
