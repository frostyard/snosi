#!/usr/bin/env bash
# Loaded only by this shell's interactive Snow loader.
if type -P starship >/dev/null &&
   ! declare -F starship_precmd >/dev/null; then
    if [[ ${__SNOW_STARSHIP_FALLBACK-} == 1 && ${STARSHIP_CONFIG-} == /usr/share/snow/shell/starship.toml ]]; then
        unset STARSHIP_CONFIG __SNOW_STARSHIP_FALLBACK
    fi
    if [[ ! -v STARSHIP_CONFIG && ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml" && ! -L "${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml" && ! -e "$HOME/.config/starship.toml" && ! -L "$HOME/.config/starship.toml" ]]; then
        export STARSHIP_CONFIG=/usr/share/snow/shell/starship.toml
        export __SNOW_STARSHIP_FALLBACK=1
        __snow_starship_fallback=1
    fi
    eval "$(command starship init bash)"
fi
