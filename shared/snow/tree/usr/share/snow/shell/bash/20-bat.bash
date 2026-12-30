#!/usr/bin/env bash
# Loaded only by this shell's interactive Snow loader.
if type -P bat >/dev/null && ! alias cat >/dev/null 2>&1 && ! declare -F cat >/dev/null; then
    # Check the first PATH result as well as any cached Bash command.
    case $(type -ap cat) in
        /usr/bin/cat|/bin/cat|/usr/bin/cat$'\n'*|/bin/cat$'\n'*)
            case $(type -P cat) in
                /usr/bin/cat|/bin/cat) alias cat='bat' ;;
            esac ;;
    esac
fi
