#!/usr/bin/env bash
# Loaded only by this shell's interactive Snow loader.
if type -P direnv >/dev/null && ! declare -F _direnv_hook >/dev/null; then
    eval "$(command direnv hook bash)"
fi
