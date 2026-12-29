#!/usr/bin/env bash
# Loaded only by this shell's interactive Snow loader.
if type -P bat >/dev/null && ! alias cat >/dev/null 2>&1 && ! declare -F cat >/dev/null; then
    alias cat='bat'
fi
