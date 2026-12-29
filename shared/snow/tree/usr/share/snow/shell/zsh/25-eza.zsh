# Loaded only by this shell's interactive Snow loader.
if (( $+commands[eza] && ! $+aliases[ls] && ! $+functions[ls] )); then
    alias ls='eza'
fi
