# Loaded only by this shell's interactive Snow loader.
if (( $+commands[eza] && ! $+aliases[ls] && ! $+galiases[ls] && ! $+functions[ls] )); then
    case $(whence -p ls) in
        /usr/bin/ls|/bin/ls) alias ls='eza' ;;
    esac
fi
