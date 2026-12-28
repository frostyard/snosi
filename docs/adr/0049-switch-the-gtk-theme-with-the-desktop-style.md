# 0049 — Switch the GTK theme with the desktop style

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

GTK 4 applications without libadwaita take their look from `gtk-theme`. GTK
4.18, which trixie ships, does not read `color-scheme` for them, and its CSS has
no `prefers-color-scheme` query (GTK 4.20 added both). The Snow theme always
imports GTK's dark stylesheet. With the light style these windows therefore
stay dark, and an application that draws its own light header under GTK's
window buttons, such as ChairLift, gets white buttons on a light bar.

One theme name cannot give GTK 4.18 both looks, so something must change the
name when the style changes.

## Decision

Amend the GTK 4 part of [ADR-0034](0034-snow-gtk-theme.md), per suite
([ADR-0037](0037-build-forky-as-a-second-suite.md)).

**Trixie** (`shared/suite/trixie/snow-tree`). Snow and Snowfield ship a second
theme, `Snow-light`: GTK's light stylesheet for GTK 4, and Snow's own GTK 3
stylesheet unchanged. The user service `snow-gtk-style.service` watches
`color-scheme` and sets `gtk-theme` to `Snow-light` while the style is not dark.

The service never writes a user's settings. It writes to a dconf database of
its own, `service-db:shm/snow_gtk_style`, which dconf keeps only in
`XDG_RUNTIME_DIR`. `/etc/dconf/profile/user` reads that database last. The order
alone therefore decides that a `gtk-theme` set by the user or an administrator
wins, also one set at the same moment.

It reads the style through the dconf profile of the session, whichever that is.
It writes without a profile: it calls dconf's service on the session bus and
names its database (`/ca/desrt/dconf/shm/snow_gtk_style`, the call that GSettings
makes itself). So no local or mandatory profile can send its write to a user's
database.

Where it is not sure to be wanted, it sets nothing and the theme stays `Snow`:
when `gtk-theme` is locked, also without a value, and when a theme named `Snow`
or `Snow-light` comes before the image's in GTK's search path. Under a profile
that does not list its database, what it sets has no effect. A user's
`~/.config/gtk-4.0/gtk.css` still loads above either theme.

**Forky** (`shared/suite/forky/snow-tree`). GTK 4.24 follows the style itself, so
`Snow/gtk-4.0/gtk.css` imports GTK's stylesheet that holds the light, dark and
high-contrast themes. No service, second theme or extra database ships.

## Consequences

- GTK 4 applications without libadwaita follow the style, also while open.
  One that asks for the dark theme itself (`gtk-application-prefer-dark-theme`)
  stays dark.
- If dconf refuses a later write, the value set before stays until a later
  write succeeds or the session ends. After a refused switch to dark that value
  is `Snow-light`.
  Libadwaita and GTK 3 applications look as before; GTK 3 stays dark in both.
- Nothing persistent is written. The setting is gone after a logout, a power
  loss or a rollback, and an older image or forky never reads it. A killed
  service restarts.
- A machine whose `/etc/dconf/profile/user` was changed locally keeps that file.
  These applications then stay dark until it gets the line
  `service-db:shm/snow_gtk_style` at its end. That local file, with the line,
  carries over to forky. Nothing fills the database there, so the theme is right,
  but the warning below stays until the line is removed.
- A program that reads settings without a session bus, such as `gsettings` from
  a root service, prints one dconf warning about the missing database. The value
  it reads is right.
- Each trixie session runs one small Python process (about 13 MB).
- An opt-out is `systemctl --user mask --now snow-gtk-style.service`, or any
  own `gtk-theme`.
- When trixie goes, `shared/suite/trixie/snow.conf` and its tree go with it.
- The bus call is dconf's own protocol, not a public API. Trixie keeps dconf
  0.40. If dconf does not accept the call at all, the service fails at
  its start and the theme stays `Snow`.

## Alternatives considered

- **Setting `gtk-theme` in the user's own database:** the service could not tell
  its value from the same choice by the user, a write could replace a choice
  made at the same moment, and a value left by a crash names a theme that an
  older image does not have.
- **A dconf profile for the service, with its database first:** a local profile
  of the same name replaces it and can name the user's database, and its fixed
  list misses a style or a lock that the session's own profile reads.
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
- **The same service on forky:** GTK there does not need it.

## References

- Shapes: [Snow GTK theme](../design/overview.md#snow-gtk-theme),
  [testing](../design/testing.md)
- Builds on: [ADR-0034](0034-snow-gtk-theme.md),
  [ADR-0037](0037-build-forky-as-a-second-suite.md),
  [ADR-0046](0046-preset-new-unit-names-on-upgrade.md),
  [ADR-0048](0048-let-libadwaita-follow-the-desktop-style.md)
