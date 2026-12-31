#!/usr/bin/env bash
# Optional: source this at the end of the user's .bashrc.
__snow_shell_load() {
    [[ $- == *i* && $EUID != 0 && $UID == "$EUID" ]] || return 0
    [[ ${__snow_shell_loaded-} != 1 ]] || return 0
    __snow_shell_loaded=1
    local __snow_starship_fallback="" __snow_eza_alias=""
    local conf=${XDG_CONFIG_HOME:-$HOME/.config} item link snippet
    [[ $conf == /* ]] || conf=$HOME/.config
    # A nested shell must opt in again rather than inherit Snow's icons.
    if [[ ${__SNOW_STARSHIP_FALLBACK-} == 1 && ${STARSHIP_CONFIG-} == /usr/share/snow/shell/starship-icons.toml ]]; then
        export STARSHIP_CONFIG=/usr/share/snow/shell/starship.toml
    fi
    # Fixed, sorted inventory: regular files and foreign links are not ours.
    for item in 10-starship 11-starship-icons 20-bat 25-eza 26-eza-icons 30-zoxide 40-fzf 85-direnv 90-atuin; do
        link=$conf/snow/shell/bash.d/$item.bash
        snippet=/usr/share/snow/shell/bash/$item.bash
        [[ -L $link && -f $snippet && -r $snippet ]] || continue
        [[ $(/usr/bin/readlink -- "$link") == "$snippet" ]] || continue
        # Source immutable image content, not the mutable link. Continue
        # after an ordinary failure or a syntax error in any one snippet.
        # shellcheck source=/dev/null
        . "$snippet" || :
    done
}
__snow_shell_load
unset -f __snow_shell_load
