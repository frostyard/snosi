# Optional: source this at the end of the user's config.fish.
if status is-interactive; and test (/usr/bin/id -u) != 0; and not set -q __snow_shell_loaded
    set -g __snow_shell_loaded 1
    set -l conf "$HOME/.config"
    if string match -q '/*' -- "$XDG_CONFIG_HOME"
        set conf "$XDG_CONFIG_HOME"
    end
    set -l __snow_starship_fallback 0
    set -l __snow_eza_alias 0
    # A nested shell must opt in again rather than inherit Snow's icons.
    if test "$__SNOW_STARSHIP_FALLBACK" = 1; and test "$STARSHIP_CONFIG" = /usr/share/snow/shell/starship-icons.toml
        set -gx STARSHIP_CONFIG /usr/share/snow/shell/starship.toml
    end
    for item in 10-starship 11-starship-icons 20-bat 25-eza 26-eza-icons 30-zoxide 40-fzf 85-direnv 90-atuin
        set -l link "$conf/snow/shell/fish.d/$item.fish"
        set -l snippet "/usr/share/snow/shell/fish/$item.fish"
        if test -L "$link"; and test -f "$snippet"; and test -r "$snippet"
            if test "$(/usr/bin/readlink -- "$link")" = "$snippet"
                source "$snippet"; or true
            end
        end
    end
end
