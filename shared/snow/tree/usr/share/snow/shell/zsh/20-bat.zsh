# Loaded only by this shell's interactive Snow loader.
if (( $+commands[bat] && ! $+aliases[cat] && ! $+galiases[cat] && ! $+functions[cat] )); then
    # Check the first PATH result as well as any cached Zsh command.
    case $(whence -ap 'cat') in
        /usr/bin/cat|/bin/cat|/usr/bin/cat$'\n'*|/bin/cat$'\n'*)
            case $(whence -p 'cat') in
                /usr/bin/cat|/bin/cat) alias cat='bat' ;;
            esac ;;
    esac
fi
