# Loaded only by this shell's interactive Snow loader.
if command -sq atuin; and not functions -q _atuin_search; and not functions -q tv_shell_history; and not begin; bind ctrl-r; bind -M insert ctrl-r; end 2>/dev/null | string match -q '*fzf-history-widget*'
    set -gx ATUIN_AUTO_SYNC false
    set -gx ATUIN_UPDATE_CHECK false
    set -gx ATUIN_DAEMON__ENABLED false
    command atuin init fish --disable-up-arrow | source
end
