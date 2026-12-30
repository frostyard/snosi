# fzf --fish also takes Shift+Tab. Use the keys-only file.
if command -sq fzf; and not functions -q fzf_key_bindings; and not functions -q fzf-file-widget; and not functions -q tv_smart_autocomplete
    if test -n "$HOMEBREW_PREFIX"; and test -r "$HOMEBREW_PREFIX/opt/fzf/shell/key-bindings.fish"
        set -lx FZF_CTRL_R_COMMAND ''
        set -lx FZF_ALT_C_COMMAND ''
        source "$HOMEBREW_PREFIX/opt/fzf/shell/key-bindings.fish"
    end
end
