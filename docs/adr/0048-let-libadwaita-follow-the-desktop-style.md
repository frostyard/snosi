# 0048 — Let libadwaita follow the desktop style

- **Status:** Accepted; Forky amendment in [ADR-0068](0068-restore-snow-blue-in-forky-dark-style.md)
- **Date:** 2026-12-27

## Context

Snow's user-priority GTK 4 stylesheet overrides libadwaita's window, text
and other colours. GTK 4.18 cannot put these rules behind a
`prefers-color-scheme` query. Settings switches its style when asked, but
Snow's stylesheet keeps its window dark.

## Decision

Amend the libadwaita part of [ADR-0034](0034-snow-gtk-theme.md): stop copying
a GTK 4 user stylesheet into new homes. Keep
`/usr/share/themes/Snow/libadwaita/gtk.css` as a comment-only file so existing
imports resolve without applying rules. Do not rewrite users' files.

## Consequences

Settings and other libadwaita apps use stock Adwaita colours in both styles,
including stock dark colours by default instead of Snow's blue palette.
Users' separately added CSS can still override those colours. The default
style, GTK 3 and non-libadwaita GTK 4 themes, and wallpaper pair are unchanged.

## Alternatives considered

- **Delete the import target:** Existing homes would get a GTK import warning.
- **Switch user CSS on style changes:** This would require managing files in
  users' homes and still would not follow per-app style choices.

## References

- Shapes: [Snow GTK theme](../design/overview.md#snow-gtk-theme),
  [testing](../design/testing.md)
