# Homebrew bundles

On Snow and Snowfield, open Apps → Bundles in Snow Manager to preview the
packages in each bundle. Installing a bundle installs the whole set.

In a terminal, see the bundles on your image:

    ls /usr/share/snow/bundles/*.Brewfile

Use cat to see the full package list. For example, to see the everyday tools:

    cat /usr/share/snow/bundles/everyday-terminal.Brewfile

Install that bundle:

    brew bundle --file=/usr/share/snow/bundles/everyday-terminal.Brewfile

To install one tool instead of a whole bundle, use brew install with its
formula name. For a single font, use brew install --cask with its cask name.
Installing a bundle does not set up your shell, select a font, or initialize
chezmoi. If you installed the old CLI bundle, its packages
are not uninstalled by the image update.

## For maintainers

Use one description comment on the first line, then plain brew or cask
entries with unqualified Homebrew names. Snow Manager reads the description
and previews the entries. Do not add taps, Ruby logic or setup commands.
