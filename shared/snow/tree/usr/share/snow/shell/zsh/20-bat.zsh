# Loaded only by this shell's interactive Snow loader.
if (( $+commands[bat] && ! $+aliases[cat] && ! $+galiases[cat] && ! $+functions[cat] )); then
    case $(whence -p cat) in
        /usr/bin/cat|/bin/cat) alias cat='bat' ;;
    esac
fi
