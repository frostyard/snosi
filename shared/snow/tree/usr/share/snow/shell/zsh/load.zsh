# Optional: source this at the end of the user's .zshrc.
__snow_shell_load() {
    [[ -o interactive && $EUID != 0 && $UID == "$EUID" ]] || return 0
    [[ ${__snow_shell_loaded-} != 1 ]] || return 0
    __snow_shell_loaded=1
    local conf=${XDG_CONFIG_HOME:-$HOME/.config} item link snippet
    [[ $conf == /* ]] || conf=$HOME/.config
    # Fixed, sorted inventory: regular files and foreign links are not ours.
    for item in 10-starship 20-bat 25-eza 30-zoxide 40-fzf 85-direnv 90-atuin; do
        link=$conf/snow/shell/zsh.d/$item.zsh
        snippet=/usr/share/snow/shell/zsh/$item.zsh
        [[ -L $link && -f $snippet && -r $snippet ]] || continue
        [[ $(/usr/bin/readlink -- "$link") == "$snippet" ]] || continue
        # Source immutable image content, not the mutable link. Continue
        # after an ordinary failure or a syntax error in any one snippet.
        . "$snippet" || :
    done
}
__snow_shell_load
unfunction __snow_shell_load
