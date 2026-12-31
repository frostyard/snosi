# Loaded only by this shell's interactive Snow loader.
if (( $+commands[zoxide] && ! $+galiases[z] && ! $+galiases[zi] )) && ! whence 'z' >/dev/null && ! whence 'zi' >/dev/null; then
    eval "$(command zoxide init zsh)"
fi
