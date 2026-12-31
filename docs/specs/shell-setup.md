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

Use an absolute `XDG_CONFIG_HOME` if set; otherwise use `~/.config`.
In its `snow/shell/<shell>.d/`, each link's **literal target** is
`/usr/share/snow/shell/<shell>/<ID>.<shell>`. For example, a link named
`30-zoxide.bash` points to `/usr/share/snow/shell/bash/30-zoxide.bash`.

| ID | Job |
|---|---|
| `10-starship` | Prompt; replaces the current prompt if enabled. |
| `20-bat` | Optional cat alias, only for `/usr/bin/cat` or `/bin/cat`; keep a custom alias, function or program earlier on PATH. |
| `25-eza` | Optional ls alias, only for `/usr/bin/ls` or `/bin/ls`; keep a custom alias, function or program earlier on PATH. The exact stock Debian Bash and Fish colour wrappers can be replaced. |
| `30-zoxide` | Adds z and zi only when neither is an alias, function, program or (in Fish) abbreviation. Never replaces cd. |
| `40-fzf` | Ctrl+T picks files via Homebrew's keys-only file. This snippet does not set up fzf history, directory shortcuts or completion. In Bash, that file also makes Ctrl+Z switch between Emacs and vi editing modes and adds an internal redraw binding. |
| `85-direnv` | Environment hook; a project .envrc must still be allowed. |
| `90-atuin` | Ctrl+R searches history; in Bash and Zsh's vi command mode, use `/`. It does not take Up. No automatic sync, update checks or daemon in this setup. |

The recommended set leaves the cat and ls aliases off. Don't use overlapping
picker/history bindings (e.g. Television or full fzf setup) or standalone
Bash preexec on top of Atuin. The snippets skip recognized conflicts; they
cannot infer every custom keybinding or prompt framework. The supplied
Starship fallback uses palette colours and no icon font and never replaces
the person's Starship config. No font is selected automatically.

Remove a link to turn off one tool or remove the marked line to stop loading
all of them. In either case reopen the shell. Ordinary shell scripts, root
shells, and shells without the image loader do not load these snippets.

See [ADR-0064](../adr/0064-opt-in-to-shell-setup-with-links.md).
