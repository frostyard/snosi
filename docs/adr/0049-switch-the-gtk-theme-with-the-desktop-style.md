# 0049 — Switch the GTK theme with the desktop style

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

GTK 4 applications without libadwaita take their look from `gtk-theme`. GTK
4.18, which Snow ships, does not read `color-scheme` for them, and its CSS has
no `prefers-color-scheme` query (GTK 4.20 added both). The Snow theme always
imports GTK's dark stylesheet. With the light style these windows therefore
stay dark, and an application that draws its own light header under GTK's
window buttons, such as ChairLift, gets white buttons on a light bar.

One theme name cannot give GTK 4.18 both looks, so something must change the
name when the style changes.

## Decision

Amend the GTK 4 part of [ADR-0034](0034-snow-gtk-theme.md). Snow and Snowfield
ship a second theme, `Snow-light`: GTK's light stylesheet for GTK 4, and
Snow's own GTK 3 stylesheet unchanged.

The user service `snow-gtk-style.service` (`/usr/libexec/snow-gtk-style`)
watches `color-scheme`. While the style is not dark it sets the user's
`gtk-theme` to `Snow-light`. When the style is dark, and when the service
stops, it resets the key, so the default `Snow` applies.

It acts only on Snow's own default. It changes nothing when:

- the user has set another `gtk-theme`, or `Snow` explicitly;
- an administrator's default is not `Snow`, or the key is locked;
- a theme named `Snow` or `Snow-light` comes before the image's in GTK's
  search path.

A user's `~/.config/gtk-4.0/gtk.css` still loads above either theme.

## Consequences

- GTK 4 applications without libadwaita follow the style, also while open.
  Libadwaita and GTK 3 applications look as before; GTK 3 stays dark in both.
- With the light style, `gtk-theme` reads `Snow-light`, a user value. It is
  removed at logout. After a crash or power loss it stays until the next
  login; an older image without that theme then shows GTK's light default.
- Each session runs one small Python process (about 13 MB).
- An opt-out is `systemctl --user mask --now snow-gtk-style.service`, or any
  own `gtk-theme`.
- Once every suite ships GTK 4.20 or later, `Snow/gtk-4.0/gtk.css` can import
  GTK's stylesheet that follows the style, and the service and `Snow-light`
  can go.

## Alternatives considered

- **A `gtk-dark.css` variant beside a light `gtk.css`:** GTK 4.18 picks the
  variant from `gtk-application-prefer-dark-theme`, which the desktop style
  does not set, so these windows would be light in the dark style.
- **That setting in `settings.ini`:** it is fixed for both styles, and
  libadwaita warns about it and does not support it.
- **GTK's own theme as the default:** the same light windows in the dark style.
- **CSS that recolours only the window buttons:** no selector in 4.18 knows the
  style. One colour for both is weak in both, and plain windows stay dark.
- **Rewriting `~/.config/gtk-4.0/gtk.css` on a change:** it is the user's file,
  and it also overrides libadwaita, which
  [ADR-0048](0048-let-libadwaita-follow-the-desktop-style.md) just stopped.
- **A fix in ChairLift:** it leaves every other such application dark.
- **A GNOME Shell extension:** it breaks on Shell updates, and users can turn
  all extensions off.
- **Waiting for GTK 4.20:** trixie does not get it.

## References

- Shapes: [Snow GTK theme](../design/overview.md#snow-gtk-theme),
  [testing](../design/testing.md)
- Builds on: [ADR-0034](0034-snow-gtk-theme.md),
  [ADR-0046](0046-preset-new-unit-names-on-upgrade.md),
  [ADR-0048](0048-let-libadwaita-follow-the-desktop-style.md)
