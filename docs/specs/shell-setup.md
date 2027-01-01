# Optional shell setup

Snow and Snowfield install these optional snippets without activating them.
[Bash completion for Homebrew](../design/overview.md#homebrew-completion) is separate.

## Loader and links

Add one line at the **end** of the chosen file. Bash login shells need to
read `~/.bashrc` too. Dotfile managers should add the line in the source
template, not in the generated file.

| Shell | Startup file |
|---|---|
| Bash | `~/.bashrc` |
| Zsh | `$ZDOTDIR/.zshrc` if set, otherwise `~/.zshrc` |
| Fish | `$XDG_CONFIG_HOME/fish/config.fish` or `~/.config/fish/config.fish` |

```bash
[ ! -r /usr/share/snow/shell/bash/load.bash ] || . /usr/share/snow/shell/bash/load.bash # Snow shell setup
```

```zsh
[ ! -r /usr/share/snow/shell/zsh/load.zsh ] || . /usr/share/snow/shell/zsh/load.zsh # Snow shell setup
```

```fish
test ! -r /usr/share/snow/shell/fish/load.fish; or source /usr/share/snow/shell/fish/load.fish # Snow shell setup
```

Snow Manager can preview and ask before adding or removing the marked
line; managed or symlinked startup files are copy-only. If your startup
file already has the line, keep it: the same loader reads the new choices.
The image never adds the line itself.

Use an absolute `XDG_CONFIG_HOME` if set; otherwise use `~/.config`.
In its `snow/shell/<shell>.d/`, each link's **literal target** is
`/usr/share/snow/shell/<shell>/<ID>.<shell>`. For example, a link named
`30-zoxide.bash` points to `/usr/share/snow/shell/bash/30-zoxide.bash`.

| ID | Job |
|---|---|
| `10-starship` | Prompt; replaces the current prompt if enabled. |
| `11-starship-icons` | Add Nerd Font icons to Snow's Starship fallback, if selected by `10-starship`. |
| `20-bat` | Optional cat alias, only for `/usr/bin/cat` or `/bin/cat`; keep a custom alias, function or program earlier on PATH. |
| `25-eza` | Optional ls alias, only for `/usr/bin/ls` or `/bin/ls`; keep a custom alias, function or program earlier on PATH. The exact stock Debian Bash and Fish colour wrappers can be replaced. |
| `26-eza-icons` | Add `--icons=auto` to Snow's eza alias, if set by `25-eza`. |
| `30-zoxide` | Adds z and zi only when neither is an alias, function, program or (in Fish) abbreviation. Never replaces cd. |
| `40-fzf` | Ctrl+T picks files via Homebrew's keys-only file. This snippet does not set up fzf history, directory shortcuts or completion. In Bash, that file also makes Ctrl+Z switch between Emacs and vi editing modes and adds an internal redraw binding. |
| `85-direnv` | Environment hook; a project .envrc must still be allowed. |
| `90-atuin` | Ctrl+R searches history; in Bash and Zsh's vi command mode, use `/`. It does not take Up. No automatic sync, update checks or daemon in this setup. |

The recommended set leaves the cat and ls aliases off. Don't use overlapping
picker/history bindings (e.g. Television or full fzf setup) or standalone
Bash preexec on top of Atuin. The snippets skip recognized conflicts; they
cannot infer every custom keybinding or prompt framework. The supplied
Starship fallback uses palette colours without Nerd Font icons by default
and never replaces the person's Starship config. No font is selected
automatically.

Remove a link to turn off one tool or remove the marked line to stop loading
all of them. In either case reopen the shell. Ordinary shell scripts, root
shells, and shells without the image loader do not load these snippets.

See [ADR-0064](../adr/0064-opt-in-to-shell-setup-with-links.md).

## Optional Nerd Font icons

A compatible Snow Manager exposes the icon choices under **Fonts**. On the
image side the two icon links are separate opt-ins; neither turns on its
base tool. They run after the corresponding base snippets, only when the
marked startup line is read in an interactive, non-root shell. Settings
after the line can still override the loaded choices. Removing an icon
link leaves the base tool link alone. Older images ignore the new link IDs.

A personal `STARSHIP_CONFIG` or `starship.toml` (including a symlink) still
wins over the image fallback. A fallback path exported by Snow is identified
by its exact image path and `__SNOW_STARSHIP_FALLBACK=1`. The loader resets
an inherited icon fallback to the plain one; when the Starship snippet next
initializes the prompt it checks for a personal config again. The eza icon
snippet only extends the alias Snow created in this load, not a custom `ls`
alias, function or executable.

`terminal-nerd-font` requires the Ptyxis/Igloo session marker `PTYXIS_PROFILE`
and at least one readable host terminal schema. Every readable terminal
schema must report `use-system-font=true`; a compatibility launcher is not a
settings schema. After stripping the size, the GNOME desktop monospace
setting must equal an installed monospace Nerd Font family reported by
fontconfig or start with that family followed by a space. The longest
matching family wins. The font listing runs in a read-only filesystem
view, including the home font directories, so it cannot create or refresh
font caches there. A failed check leaves the base setup without Snow's
icons. Open a fresh terminal after changing the font or icon choices.
The image snippets do not install or select fonts, change terminal
profiles, or edit startup files.

See [ADR-0082](../adr/0082-offer-opt-in-terminal-icons.md).
