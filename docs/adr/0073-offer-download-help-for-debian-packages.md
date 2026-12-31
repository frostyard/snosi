# 0073 — Offer download help for Debian packages

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Snow and Snowfield offer File Roller as a core Flatpak. Debian's `gnome-session-common`
prioritizes it for Debian packages when GNOME Software is absent. Sending
that download to an archive app does not explain where to get Snow apps.

## Decision

Set `application/vnd.debian.binary-package` in Snow's
`/etc/xdg/gnome-mimeapps.list`, ahead of Debian's
`/usr/share/applications/gnome-mimeapps.list`. GIO normalizes Debian's
`application/x-deb` alias to the same type. Keep File Roller's associations
and do not write user choices.

`org.frostyard.Snow.AppDownload.desktop` runs an unprivileged opener. For a
Debian package it tries the first exact-type handler in GIO association
order, skipping itself and File Roller. GIO launches the desktop entry with
its normal file or URI handling. If no eligible handler is found or its launch
fails, the opener starts the shared help window without the file.

## Consequences

File Roller remains available in Open With. An explicit Open With choice or
saved user default bypasses Snow's opener. A compatible package viewer can
receive the file even when it has not been set as the default. Archive
associations and APT are unchanged. The help window never installs or runs
the file.

## Alternatives considered

- **Use a fallback association or a late XDG data default:** Debian's
  higher-priority GNOME defaults would still take precedence.
- **Remove File Roller's MIME claim:** that would also remove the ability to
  select it from Open With without adding a separate association.

## References

- Shapes: [Default applications](../design/overview.md#default-applications),
  [VM checks](../design/testing.md#snow-app-downloads)
- Builds on: [ADR-0071](0071-offer-appimage-help-on-snow.md)
