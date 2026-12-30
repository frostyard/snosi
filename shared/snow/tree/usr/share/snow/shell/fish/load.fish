# Optional: source this at the end of the user's config.fish.
if status is-interactive; and test (/usr/bin/id -u) != 0; and not set -q __snow_shell_loaded
    set -g __snow_shell_loaded 1
    set -l conf "$HOME/.config"
    if string match -q '/*' -- "$XDG_CONFIG_HOME"
        set conf "$XDG_CONFIG_HOME"
    end
    for item in 10-starship 20-bat 25-eza 30-zoxide 40-fzf 85-direnv 90-atuin
        set -l link "$conf/snow/shell/fish.d/$item.fish"
        set -l snippet "/usr/share/snow/shell/fish/$item.fish"
        if test -L "$link"; and test -f "$snippet"; and test -r "$snippet"
            if test "$(/usr/bin/readlink -- "$link")" = "$snippet"
                source "$snippet"; or true
            end
        end
    end
end
