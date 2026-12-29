#!/usr/bin/env bash
# Loaded only by this shell's interactive Snow loader.
if type -P atuin >/dev/null && [[ ${__atuin_initialized-} != true &&
    -z ${bash_preexec_imported-}${__bp_imported-}${BLE_VERSION-} ]] &&
    ! declare -F tv_shell_history >/dev/null &&
    ! { bind -m emacs-standard -X; bind -m vi-insert -X; } | grep -Fq '__fzf_history__'; then
    export ATUIN_AUTO_SYNC=false ATUIN_UPDATE_CHECK=false ATUIN_DAEMON__ENABLED=false
    eval "$(command atuin init bash --disable-up-arrow)"
fi
