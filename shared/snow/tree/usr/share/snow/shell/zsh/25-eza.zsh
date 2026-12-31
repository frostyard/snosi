# Loaded only by this shell's interactive Snow loader.
if (( $+commands[eza] && ! $+aliases[ls] && ! $+galiases[ls] && ! $+functions[ls] )); then
    # Check the first PATH result as well as any cached Zsh command.
    case $(whence -ap 'ls') in
        /usr/bin/ls|/bin/ls|/usr/bin/ls$'\n'*|/bin/ls$'\n'*)
            case $(whence -p 'ls') in
                /usr/bin/ls|/bin/ls) alias ls='eza' && __snow_eza_alias=1 ;;
            esac ;;
    esac
fi
