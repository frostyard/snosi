# 0056 — Use Igloo on Forky Snow

- **Status:** Proposed
- **Date:** 2026-12-28

## Context

Igloo adds nsl machine integration to a Ptyxis-based terminal. Its native
package is published in the Frostyard Forky APT repository. Snow needs a
terminal that works before the user installs any Flatpaks, including on
update from a deployment with Ptyxis. Trixie still needs its existing
terminal. Bootc rolls back the image, not the user's settings or favorites.

## Decision

Select `frostyard-igloo-terminal` and `python3-nautilus` only in the Forky
Snow package fragment, and move `ptyxis` to the Trixie fragment. Igloo owns
Files' menu provider for folders with a local filesystem path; the image
explicitly installs its recommended loader because it builds without
Recommends.

Keep `org.gnome.Ptyxis.desktop` as the visible Terminal launcher on Forky.
It runs Igloo, with Igloo's window class for dock grouping. The canonical
`org.frostyard.Igloo.desktop` entry remains addressable but is hidden from
app search. The image provides a `ptyxis` command alias, rather than
rewriting user keybindings, favorites, or Logomenu settings. Forky supplies
an overridable Ctrl+Alt+T default and points the Logo Menu's default
Terminal command and the separate Bold Brew desktop launcher at Igloo.
Trixie supplies the same overridable binding with its existing
`/usr/bin/ptyxis --new-window` command; Forky's shortcut file and command stay
unchanged.

## Consequences

- Snowfield shares each suite's selection. Products other than Snow and
  Snowfield receive neither launcher hook nor shortcut. Trixie Snow and
  Snowfield receive their own Ptyxis shortcut, not the Forky Igloo hook.
- Existing pins to the Ptyxis desktop ID and shortcuts calling `ptyxis`
  resolve to the booted image's terminal. On both suites, new and existing
  accounts that have not set a custom keybinding list receive the factory
  Ctrl+Alt+T binding; any existing list takes precedence. Rolling back selects
  the older deployment's launcher, command and factory defaults; the image does
  not migrate dconf or favorites. Igloo's own
  first-use import of compatible Ptyxis preferences does not remove the
  Ptyxis data.
- The Igloo Flatpak can remain installed, but it shares the canonical
  desktop and D-Bus application ID with the native package. Both are not
  supported as independent simultaneous instances. The image does not
  select the Flatpak for its own launchers or change Flatpak installation
  state. See the [desktop design](../design/overview.md#snow-terminal) for
  the limits and how to launch a particular build.
- Require fresh Forky boot, update from a Ptyxis deployment, rollback and
  the Flatpak-alongside case in a graphical VM before treating this as
  validated. A package check does not verify GNOME Shell window grouping.

## Alternatives considered

- **Migrate favorites or shortcuts at login:** Edits in the user's home
  outlive bootc rollback and can leave the old deployment with dead pins.
- **Make the Flatpak the default terminal:** That makes the visible terminal
  depend on Flatpak installation and a runtime on the first boot.
- **Change both suites:** The native Igloo deb targets Forky, and Trixie can
  keep the existing composition and launchers.

## References

- Shapes: [Snow terminal](../design/overview.md#snow-terminal)
- Builds on: [ADR-0037](0037-build-forky-as-a-second-suite.md),
  [Igloo's native package](https://github.com/frostyard/igloo/blob/main/docs/adr/0004-build-a-native-terminal-for-snow.md)
  and [publication](https://github.com/frostyard/igloo/blob/main/docs/adr/0005-publish-the-debian-forky-package.md) decisions.
- Guards: `test/igloo-terminal.test.mjs`, `test/suite-isolation-test.sh`.
