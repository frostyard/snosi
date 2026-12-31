# shellcheck shell=bash
# Debian's site rc and bash-completion may both source this file. Never
# activate it in a privileged shell: the Brew tree is not root-owned.
[[ $- == *i* && $EUID != 0 && $UID == "$EUID" && -x /home/linuxbrew/.linuxbrew/bin/brew ]] || return 0
shopt -oq posix && return 0

_snow_brew_command() {
    local executable
    executable=$(type -P -- "$1") &&
        [[ $executable == /home/linuxbrew/.linuxbrew/bin/* || $executable == /home/linuxbrew/.linuxbrew/sbin/* ]]
}

_snow_brew_complete() {
    local brew_file=/home/linuxbrew/.linuxbrew/etc/bash_completion.d/${1##*/}
    if [[ -f $brew_file && -r $brew_file ]] && _snow_brew_command "$1"; then
        # First use Debian's normal search (including user completions and
        # the command prefix's share/bash-completion/completions directory).
        _comp_load -- "$1" && return 124
        # Brew also links scripts named after the command in its old-style
        # directory, e.g. lazygit. Don't scan or source the directory at startup.
        # shellcheck source=/dev/null
        if . "$brew_file" && complete -p -- "${1##*/}" >/dev/null 2>&1; then
            return 124
        fi
    fi
    _comp_complete_load "$@"
}

_snow_brew_bootstrap_completion() {
    # With no ~/.bashrc (or with one that doesn't load bash-completion), defer
    # loading Debian's framework until a Brew command actually needs it.
    _snow_brew_command "$1" || return 1
    [[ -r /usr/share/bash-completion/bash_completion ]] || return 1
    local _snow_brew_saved_compspecs
    # Exclude the temporary default in a subshell, without parsing the
    # possibly multiline commands emitted by complete -p.
    _snow_brew_saved_compspecs=$(builtin complete -r -D; builtin complete -p)
    # shellcheck source=/dev/null
    . /usr/share/bash-completion/bash_completion
    # Framework startup registers some completions eagerly. Restore any
    # registrations the shell already had, but keep the new default loader.
    builtin eval -- "$_snow_brew_saved_compspecs"
    # Bash retries a command-specific compspec on status 124, not a new
    # default. Run the new loader now so the first Tab completes.
    case $(complete -p -D 2>/dev/null) in
        'complete -F _snow_brew_complete -D') _snow_brew_complete "$@" ;;
        'complete -F _comp_complete_load -D') _comp_complete_load "$@" ;;
        *) return 1 ;;
    esac
}

if declare -F _comp_complete_load >/dev/null; then
    # This is the compat-directory pass. Replace only Debian's own default,
    # not a default installed by another extension or by the user.
    if [[ $(complete -p -D 2>/dev/null) == 'complete -F _comp_complete_load -D' ]] &&
        declare -F _comp_load >/dev/null; then
        complete -D -F _snow_brew_complete
    fi
elif ! complete -p -D >/dev/null 2>&1; then
    complete -D -o bashdefault -o default -F _snow_brew_bootstrap_completion
fi
