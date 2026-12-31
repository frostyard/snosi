# 0064 — Opt in to shell setup with links

- **Status:** Accepted
- **Date:** 2026-12-29
- **Amended by:** [ADR-0073](0073-offer-opt-in-terminal-icons.md) adds an opt-in icon variant; the marked line and default fallback are unchanged.

## Context

Installing Homebrew tools does not set up key bindings, aliases or prompt
hooks. Default startup files and people's own setup differ between shells.
Changing all shells from the image, or rewriting users' dotfiles from the
desktop, would make shell changes hard to predict and undo.

## Decision

Snow and Snowfield ship inert Bash, Zsh and Fish snippets and one loader per
shell under `/usr/share/snow/shell`. A link in the user's corresponding
`snow/shell/<shell>.d` config directory is the on switch. The interactive
loader sources the image path, never the link itself. It runs only for an
unprivileged user, and never implicitly from a system startup file.

Enable the loader by placing one marked line at the end of the chosen
startup file. Snow Manager may preview and ask before adding or removing
exactly that line; managed or symlinked files are copy-only. The image
never edits a home, trusts a tap, installs a font or changes a terminal
profile for this feature. The loader and shell manager may ship independently.

## Consequences

Shell setup is off by default. On a new shell, a missing executable or missing
snippet is a no-op. Sort order is part of the contract:
prompt first, environment/history hooks late. The file picker takes Ctrl+T;
Homebrew's Bash key file also uses Ctrl+Z to switch editing modes and adds
an internal redraw binding. Atuin takes Ctrl+R, or `/` in vi command mode
in Bash and Zsh. Neither takes Tab, Shift+Tab or cd. cat and ls are
separate opt-ins. Managed Atuin setup disables automatic sync, update checks
and its daemon; direnv still requires explicit authorization.

The aliases require the system cat or ls at `/usr/bin` or `/bin`. They skip
aliases, functions and executables that already take those names, except
for Debian Bash's exact stock colour alias and Fish's stock ls wrappers.
Zoxide skips setup if either z or zi is already an alias, function or
program (also a Fish abbreviation). Hook guards recognise specific
already-loaded functions and bindings, not arbitrary shell code. Starship
honours an existing config path or file, but enabling it can still replace
another prompt. The fallback uses terminal palette colours and no Nerd Font
icons.

This is not a shell sandbox. The loader continues after normal errors and
does not read arbitrary entries in the user's directory. Run real shells
when changing a snippet or upgrading the corresponding tools.

## Alternatives considered

- **Global startup file:** runs before Debian's user Bash rc, whose stock
  ls alias can undo eza; a prompt-time override would be worse.
- **Copy every tool's lines:** works for advanced setups but makes updates,
  ordering and undo the user's problem.
- **Separate generated rc file:** a user overlay of exact links is easier to
  inspect and never overwrites someone else's configuration.

## References

- Shapes: [shell setup contract](../specs/shell-setup.md)
- Builds on: [ADR-0028, login and Homebrew environment](0028-first-login-runs-chairlift-first-run.md)
