# Loaded only by this shell's interactive Snow loader.
if command -sq starship; and not functions -q __starship_set_job_count
    if test "$__SNOW_STARSHIP_FALLBACK" = 1; and test "$STARSHIP_CONFIG" = /usr/share/snow/shell/starship.toml
        set -e -g STARSHIP_CONFIG __SNOW_STARSHIP_FALLBACK
    end
    if not set -q STARSHIP_CONFIG
        set -l conf "$HOME/.config"
        if test -n "$XDG_CONFIG_HOME"
            set conf "$XDG_CONFIG_HOME"
        end
        if not test -e "$conf/starship.toml"; and not test -L "$conf/starship.toml"; and not test -e "$HOME/.config/starship.toml"; and not test -L "$HOME/.config/starship.toml"
            set -gx STARSHIP_CONFIG /usr/share/snow/shell/starship.toml
            set -gx __SNOW_STARSHIP_FALLBACK 1
            set __snow_starship_fallback 1
        end
    end
    command starship init fish | source
end
