# Loaded only by this shell's interactive Snow loader.
if (( $+commands[bat] && ! $+aliases[cat] && ! $+functions[cat] )); then
    alias cat='bat'
fi
