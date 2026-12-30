# Loaded only by this shell's interactive Snow loader.
if command -sq bat; and not functions -q cat
    switch (command -s cat)
        case /usr/bin/cat /bin/cat
            alias cat bat
    end
end
