# Loaded only by this shell's interactive Snow loader.
if (( $+commands[starship] && ! $+functions[prompt_starship_precmd] && ! $+functions[p10k] )); then
    if [[ -z ${STARSHIP_CONFIG+x} && ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml" && ! -L "${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml" && ! -e "$HOME/.config/starship.toml" && ! -L "$HOME/.config/starship.toml" ]]; then
        export STARSHIP_CONFIG=/usr/share/snow/shell/starship.toml
    fi
    eval "$(command starship init zsh)"
fi
