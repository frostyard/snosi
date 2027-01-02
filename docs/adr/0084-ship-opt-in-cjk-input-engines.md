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

Both suites' Mozc debs include `ibus-mozc-gnome-initial-setup.desktop`.
Its script can prepend `mozc-jp` to the user's source list. Replace that
conffile with a `Hidden=true` entry via the Snow extra tree after dpkg.
Leave engine registration and the separate Xwayland helper alone.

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
