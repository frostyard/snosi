# Loaded only by this shell's interactive Snow loader.
if command -sq zoxide; and not type -q z; and not type -q zi; and not abbr --query z; and not abbr --query zi
    command zoxide init fish | source
end
