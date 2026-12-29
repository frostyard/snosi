# Loaded only by this shell's interactive Snow loader.
if command -sq direnv; and not functions -q __direnv_export_eval
    command direnv hook fish | source
end
