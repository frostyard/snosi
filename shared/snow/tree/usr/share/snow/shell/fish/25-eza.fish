# Loaded only by this shell's interactive Snow loader.
if command -sq eza
    switch (command -s ls)
        case /usr/bin/ls /bin/ls
            if not functions -q ls
                alias ls eza; and set __snow_eza_alias 1
            else
                # Match only the two stock origins, not a user's functions/ls.fish.
                switch (functions --details ls)
                    case /usr/share/fish/functions/ls.fish embedded:functions/ls.fish
                        alias ls eza; and set __snow_eza_alias 1
                end
            end
    end
end
