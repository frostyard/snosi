#!/usr/bin/env bash
# Loaded only by this shell's interactive Snow loader.
if type -P eza >/dev/null && ! declare -F ls >/dev/null; then
    # Debian's stock .bashrc creates exactly this alias; preserve any other.
    if ! alias ls >/dev/null 2>&1 || [[ $(alias ls) == "alias ls='ls --color=auto'" ]]; then
        # Check the first PATH result as well as any cached Bash command.
        case $(type -ap ls) in
            /usr/bin/ls|/bin/ls|/usr/bin/ls$'\n'*|/bin/ls$'\n'*)
                case $(type -P ls) in
                    /usr/bin/ls|/bin/ls) alias ls='eza' && __snow_eza_alias=1 ;;
                esac ;;
        esac
    fi
fi
