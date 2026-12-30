# Loaded only by this shell's interactive Snow loader.
if (( $+commands[atuin] && ! $+functions[_atuin_search] && ! $+functions[_tv_shell_history] )) &&
   ! { bindkey -M emacs '^R'; bindkey -M viins '^R'; } | grep -Fq 'fzf-history-widget'; then
    export ATUIN_AUTO_SYNC=false ATUIN_UPDATE_CHECK=false ATUIN_DAEMON__ENABLED=false
    eval "$(command atuin init zsh --disable-up-arrow)"
fi
