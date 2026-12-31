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

Ship one copy of the two alias stylesheets on Snow and Snowfield, on both
suites, under `/usr/share/snow/flatpak-gtk-themes/x86_64/3.22`.
`snow-flatpak-gtk-themes.conf` creates plain `L` symlinks for the two theme
IDs' `x86_64` directories under `/var/lib/flatpak/extension`. Flatpak treats
them as unmaintained runtime extensions, found by user and system apps.
Link the architecture directory, not the `3.22` leaf: Flatpak enumerates
real ID directories and looks up the branch beneath each. After rollback
the old links may dangle, but the missing branch is ignored and nothing
tries to mount it. Plain `L` preserves an existing architecture directory.

## Consequences

- No app overrides, permissions grants, session environment changes,
  or writes to user settings. Native GTK 3, GTK 4 and libadwaita keep
  their existing theme paths and style behavior. A choice of a different
  GTK theme name still goes through normal lookup.
- Both new and existing sessions can load the aliases on the next boot
  without reinstalling LibreOffice. The aliases are not installed refs;
  Flatpak list, update, repair and uninstall manage the usual refs only.
- Same-name managed refs and local aliases can both participate in
  mounting. On Flatpak 1.16.6 a manually installed theme with normal
  priority (0) wins: Flatpak binds the local alias (priority 1000) first
  and the managed theme over it. A managed theme with priority above 1000
  can be hidden by the alias instead. Flatpak can also skip automatic
  theme downloads when a local alias already exists. This is not a
  guarantee that any managed ref always wins.
- The runtime must declare `org.gtk.Gtk3theme` and continue to ship the
  Adwaita resources. Verify both styles again if either changes.

## Alternatives considered

- **Replace the desktop's default with Adwaita:** makes it available
  inside the sandbox but also changes native GTK styling.
- **Set `GTK_THEME=Adwaita:dark` for LibreOffice:** fixes only the dark
  case and defeats the user's style and theme preferences. Setting the
  variable without a variant also overrides GTK's variant selection.
- **Use a second read-only Flatpak installation:** `flatpak uninstall --all`
  attempts to remove its managed refs and fails, even with both refs pinned.
- **Export the host Snow theme to Flatpaks:** would give them Snow's
  intentionally dark-only GTK 3 styling even in the light style and
  couple the sandbox to the host stylesheet.

## References

- Shapes: [Snow GTK theme](../design/overview.md#snow-gtk-theme),
  [testing](../design/testing.md)
- Builds on: [ADR-0034](0034-snow-gtk-theme.md),
  [ADR-0049](0049-switch-the-gtk-theme-with-the-desktop-style.md)
- [Flatpak extension points](https://docs.flatpak.org/en/latest/extension.html#extensions-or-extension-points-defined-by-runtime),
  [Flatpak 1.16.6 extension lookup](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-dir-utils.c),
  [extension mount order](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-run.c),
  [GTK 3.24 theme fallback](https://gitlab.gnome.org/GNOME/gtk/-/blob/3.24.49/gtk/gtkcssprovider.c)
