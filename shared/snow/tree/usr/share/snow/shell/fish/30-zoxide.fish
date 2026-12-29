# Loaded only by this shell's interactive Snow loader.
if command -sq zoxide; and not type -q z
    command zoxide init fish | source
end
