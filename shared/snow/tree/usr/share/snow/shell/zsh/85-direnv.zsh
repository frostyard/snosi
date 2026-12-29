# Loaded only by this shell's interactive Snow loader.
if (( $+commands[direnv] && ! $+functions[_direnv_hook] )); then
    eval "$(command direnv hook zsh)"
fi
