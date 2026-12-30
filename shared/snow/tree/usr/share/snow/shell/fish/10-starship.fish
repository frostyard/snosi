# Loaded only by this shell's interactive Snow loader.
if command -sq starship; and not functions -q __starship_set_job_count
    if not set -q STARSHIP_CONFIG
        set -l conf "$HOME/.config"
        if test -n "$XDG_CONFIG_HOME"
            set conf "$XDG_CONFIG_HOME"
        end
        if not test -e "$conf/starship.toml"; and not test -L "$conf/starship.toml"; and not test -e "$HOME/.config/starship.toml"; and not test -L "$HOME/.config/starship.toml"
            set -gx STARSHIP_CONFIG /usr/share/snow/shell/starship.toml
        end
    end
    command starship init fish | source
end
