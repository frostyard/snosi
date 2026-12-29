#!/usr/bin/env bash
# Use Homebrew's keys-only file: fzf --bash also installs completion.
# The vendor file keeps its Ctrl+Z mode switch and prompt-redraw binding.
if type -P fzf >/dev/null && ! declare -F fzf-file-widget >/dev/null && ! declare -F tv_smart_autocomplete >/dev/null &&
   [[ -n ${HOMEBREW_PREFIX:-} && -r $HOMEBREW_PREFIX/opt/fzf/shell/key-bindings.bash ]]; then
    FZF_CTRL_R_COMMAND='' FZF_ALT_C_COMMAND='' source "$HOMEBREW_PREFIX/opt/fzf/shell/key-bindings.bash"
fi
