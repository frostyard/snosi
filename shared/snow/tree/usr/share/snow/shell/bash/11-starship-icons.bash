#!/usr/bin/env bash
# Only extend the fallback set by the matching Snow snippet in this shell.
if [[ ${__snow_starship_fallback-} == 1 ]] && /usr/share/snow/shell/terminal-nerd-font; then
    export STARSHIP_CONFIG=/usr/share/snow/shell/starship-icons.toml
fi
