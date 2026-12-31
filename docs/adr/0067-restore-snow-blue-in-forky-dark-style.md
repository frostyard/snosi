# 0067 — Restore Snow blue in Forky dark style

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

[ADR-0048](0048-let-libadwaita-follow-the-desktop-style.md) stopped seeding
Snow's GTK 4 user stylesheet and left its import target empty of rules. GTK
4.18 on Trixie cannot gate those rules by colour scheme, and the user-priority
palette kept Settings dark when the user selected light style. Forky's GTK
4.24 supports colour-scheme and contrast queries in the user stylesheet
([ADR-0049](0049-switch-the-gtk-theme-with-the-desktop-style.md) explains the
suite split for GTK 4 themes).

## Decision

Amend ADR-0048 for Forky Snow and Snowfield only. Overlay
`/usr/share/themes/Snow/libadwaita/gtk.css` and seed its one-line import in
`/etc/skel/.config/gtk-4.0/gtk.css` through `shared/suite/forky/snow-tree`.
Keep the path unchanged and do not write to existing homes.

Restore [ADR-0034](0034-snow-gtk-theme.md)'s colours only inside
`@media (prefers-color-scheme: dark) and (prefers-contrast: no-preference)`.
Keep the CSS variables and their legacy named colours in that same block,
including the banner and toast colour exceptions. Do not set either form
of the accent colours or restore the old window radius. Libadwaita keeps
its own accent, light palette, and high-contrast colours.

## Consequences

- New Forky accounts and old accounts that retained the import get Snow's
  blue surfaces in normal-contrast dark style. Accounts without the import
  stay on stock libadwaita colours. No migration or session service runs.
- Trixie keeps the comment-only target and ships no import in skel. A
  Forky-created account keeps its import after a suite switch, but GTK 4.18
  reads no rules and still resolves the file without an import warning.
- The import is for native apps. A Flatpak explicitly allowed to read the
  user's GTK 4 CSS may log an import warning because its runtime has a
  different `/usr`, as with the original import. This change does not ship
  any Flatpak override.
- `test/snow-gtk-theme-test.py` guards the suite split, query, accent and
  design-token colours. When GTK or libadwaita changes, recheck the CSS
  against the upstream stylesheet and verify Settings, Files and Snow
  Manager in the desktop session, including a live style switch.

## Alternatives considered

- **Leave both suites on stock colours:** avoids a user-priority layer but
  drops Snow's dark palette even where GTK can scope it correctly.
- **Restore the entire old layer:** its unconditional rules override light
  and high-contrast colours, and its fixed accent overrides the user's choice.
- **Install or remove the import in existing homes:** would take ownership of
  user CSS and make suite switches or rollbacks mutate user files.

## References

- Shapes: [Snow GTK theme](../design/overview.md#snow-gtk-theme),
  [suite-specific content](../design/build-pipeline.md#suite-specific-content),
  [testing](../design/testing.md)
- Amends: [ADR-0048](0048-let-libadwaita-follow-the-desktop-style.md)
- Builds on: [ADR-0034](0034-snow-gtk-theme.md),
  [ADR-0037](0037-build-forky-as-a-second-suite.md),
  [ADR-0049](0049-switch-the-gtk-theme-with-the-desktop-style.md)
