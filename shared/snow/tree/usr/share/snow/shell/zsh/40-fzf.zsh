# fzf --zsh would also take Tab; source the keys-only file instead.
if (( $+commands[fzf] && ! $+functions[fzf-file-widget] && ! $+functions[_tv_smart_autocomplete] )) &&
   [[ -n ${HOMEBREW_PREFIX:-} && -r $HOMEBREW_PREFIX/opt/fzf/shell/key-bindings.zsh ]]; then
    FZF_CTRL_R_COMMAND='' FZF_ALT_C_COMMAND='' source "$HOMEBREW_PREFIX/opt/fzf/shell/key-bindings.zsh"
fi
