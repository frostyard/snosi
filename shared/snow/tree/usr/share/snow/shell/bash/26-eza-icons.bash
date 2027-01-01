#!/usr/bin/env bash
# Only extend the fallback set by the matching Snow snippet in this shell.
if [[ ${__snow_eza_alias-} == 1 ]] && /usr/share/snow/shell/terminal-nerd-font; then
    alias ls='eza --icons=auto'
fi
