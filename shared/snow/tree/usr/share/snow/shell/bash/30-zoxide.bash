#!/usr/bin/env bash
# Loaded only by this shell's interactive Snow loader.
if type -P zoxide >/dev/null && ! command -v z >/dev/null && ! command -v zi >/dev/null; then
    eval "$(command zoxide init bash)"
fi
