# 0073 — Offer opt-in terminal icons

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Snow's optional Starship fallback uses terminal palette colours without
Nerd Font icons. Icons are useful with a compatible font, but are unreadable
when the terminal lacks the glyphs. People may also have their own Starship
config or `ls` alias.

## Decision

Snow and Snowfield ship optional icon snippets for Bash, Zsh and Fish.
The existing marked line and exact-link loader still apply. The icon links
are separate from the base tool links. They select an icon variant only if
the base snippet used Snow's Starship fallback or created Snow's eza alias
and a read-only check finds a supported terminal following the desktop
monospace setting with an installed monospace Nerd Font.

## Consequences

The default fallback and non-icon setup remain available. Existing setup
lines need no change to recognize the new links after an image update.
The image does not install a font, change terminal settings, or edit shell
startup files. If the runtime check cannot verify a compatible font, the
icon snippets do not activate. Reopen the terminal after changing the font
or links. Rolling back to an image without these snippets leaves the icon
links inert in fresh terminals.

## Alternatives considered

- **Use icons whenever a Nerd Font is installed:** installation doesn't
  establish that the current terminal uses that font.
- **Rewrite personal Starship or terminal config:** would override people's
  choices and require a separate way to restore them.

## References

- Shapes: [design overview](../design/overview.md#optional-command-line-setup), [shell setup contract](../specs/shell-setup.md#optional-nerd-font-icons)
- Amends: [ADR-0064](0064-opt-in-to-shell-setup-with-links.md)
