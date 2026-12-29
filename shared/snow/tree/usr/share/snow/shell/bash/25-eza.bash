#!/usr/bin/env bash
# Loaded only by this shell's interactive Snow loader.
if type -P eza >/dev/null && ! declare -F ls >/dev/null; then
    # Debian's stock .bashrc creates exactly this alias; preserve any other.
    if ! alias ls >/dev/null 2>&1 || [[ $(alias ls) == "alias ls='ls --color=auto'" ]]; then
        alias ls='eza'
    fi
fi
