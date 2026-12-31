# 0069 — Provide stock GTK 3 fallbacks in Flatpak

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Snow's host GTK themes are not part of a Flatpak runtime, but GTK 3 on
Wayland receives their names through the Settings portal. When GTK 3
cannot load a named theme, its CSS loader tries that name without a
variant, then falls back to **light** Adwaita. LibreOffice reads the
portal's colour scheme separately and asks GTK 3 for the dark variant and
selects a matching icon palette. With the `Snow` theme missing, it can
therefore draw light icons on a light toolbar.

## Decision

Provide `org.gtk.Gtk3theme.Snow` and `org.gtk.Gtk3theme.Snow-light` as
local Flatpak runtime extensions on branch `3.22`. Each has a light and
a dark stylesheet importing only the runtime's corresponding built-in
Adwaita resource. These are aliases for the runtime, not copies or
mounts of the host Snow theme. LibreOffice continues to select the
variant itself; Flatpak apps that do not request the dark variant get
light Adwaita, just as when using stock Adwaita directly.

Build the extensions offline as part of the Snow/Snowfield image on
both suites. The installation lives under `/usr`, and Flatpak discovers
it through `/etc/flatpak/installations.d/snow-gtk-themes.conf` at lower
priority than the ordinary installation. An explicit theme choice
still goes through the normal lookup; an installation of either same
ref in the user's or ordinary system installation takes precedence.
The build uses Flatpak's user-install mode to create the standalone tree,
then makes its top directory `0755` for system-wide discovery. It pins both
refs so `flatpak uninstall --unused` does not try to remove them from `/usr`.

## Consequences

- No app overrides, permissions grants, session environment changes,
  or writes to user settings. Native GTK 3, GTK 4 and libadwaita keep
  their existing theme paths and style behavior.
- Both new and existing sessions can load the aliases on the next boot
  without reinstalling LibreOffice. The extensions have no update remote:
  the image owns their lifecycle, including rollback.
- The runtime must declare `org.gtk.Gtk3theme` and continue to ship the
  Adwaita resources. Verify both styles again if either changes.

## Alternatives considered

- **Replace the desktop's default with Adwaita:** makes it available
  inside the sandbox but also changes native GTK styling.
- **Set `GTK_THEME=Adwaita:dark` for LibreOffice:** fixes only the dark
  case and defeats the user's style and theme preferences. Setting the
  variable without a variant also overrides GTK's variant selection.
- **Export the host Snow theme to Flatpaks:** would give them Snow's
  intentionally dark-only GTK 3 styling even in the light style and
  couple the sandbox to the host stylesheet.

## References

- Shapes: [Snow GTK theme](../design/overview.md#snow-gtk-theme),
  [testing](../design/testing.md)
- Builds on: [ADR-0034](0034-snow-gtk-theme.md),
  [ADR-0049](0049-switch-the-gtk-theme-with-the-desktop-style.md)
- [Flatpak extension points](https://docs.flatpak.org/en/latest/extension.html#extensions-or-extension-points-defined-by-runtime),
  [GTK 3.24 theme fallback](https://gitlab.gnome.org/GNOME/gtk/-/blob/3.24.49/gtk/gtkcssprovider.c)
