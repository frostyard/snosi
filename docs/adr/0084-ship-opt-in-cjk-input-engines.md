# 0084 — Ship opt-in CJK input engines

- **Status:** Accepted
- **Date:** 2027-01-02

## Context

Snow and Snowfield already use IBus under GNOME. Keyboard layouts and CJK
fonts alone do not provide phonetic input for Japanese, Korean or Simplified
Chinese.

## Decision

Select `ibus-mozc`, `ibus-hangul` and `ibus-libpinyin` in the shared Snow
package list on Trixie and Forky. Keep Recommends disabled, including
`mozc-utils-gui`. Do not add spelling dictionaries or set input sources,
source order, locale or login-screen defaults.

Replace both Mozc login conffiles with `Hidden=true` entries via the Snow
extra tree after dpkg:

- `ibus-mozc-gnome-initial-setup.desktop` can prepend `mozc-jp` to the
  user's source list.
- `ibus-mozc-launch-xwayland.desktop` runs `xrefresh` at GNOME Wayland
  login to start Xwayland early for the IBus X11 bridge (`ibus-x11`).
  Let X11 clients start Xwayland when needed instead.

Leave IBus engine registration intact. These are the only XDG autostart
entries added by the engines and their required package delta on either
suite; those packages add no systemd units.

## Consequences

The three engines and their dependencies are part of each desktop image
whether or not a user chooses to add an engine. The Debian Hangul and
LibPinyin setup entries already use `NoDisplay=true`; there is no Snow
launcher to maintain.

## Alternatives considered

- **Have each user install the engines:** would not make them available in
  GNOME Settings on the stock image.
- **Install the Mozc GUI:** adds tools beyond the input engine itself.

## References

- Shapes: [Snow composition](../design/overview.md#composition-and-output),
  [adding an input source](../installing.md#type-in-japanese-korean-or-simplified-chinese).
- Builds on: [ADR-0037](0037-build-forky-as-a-second-suite.md).
