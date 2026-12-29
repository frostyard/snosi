# Homebrew bundles

On Snow and Snowfield, open Apps → Bundles in ChairLift to see what each
bundle installs. Choose a bundle to install all the packages it lists.

In a terminal, see the bundles on your image:

    ls /usr/share/snow/bundles/*.Brewfile

Read the file you want to install. For example, to see the everyday tools:

    cat /usr/share/snow/bundles/everyday-terminal.Brewfile

Install that bundle:

    brew bundle --file=/usr/share/snow/bundles/everyday-terminal.Brewfile

To install one tool instead of a whole bundle, use brew install with its
formula name. Installing a bundle does not set up your shell, select a font,
or initialize chezmoi. If you installed the old CLI bundle, its packages
are not uninstalled by the image update.

## For maintainers

Use one description comment on the first line, then plain brew or cask
entries with unqualified Homebrew names. ChairLift reads the description
and lists the entries. Do not add taps, Ruby logic or setup commands.
