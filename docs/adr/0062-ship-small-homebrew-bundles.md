# 0062 — Ship small Homebrew bundles

- **Status:** Accepted
- **Date:** 2026-12-29

## Context

Snow and Snowfield offer one large command-line bundle in ChairLift.
Installing it installs tools for unrelated tasks and adds an external tap.
ChairLift discovers plain Brewfiles and installs whole files; it does not
need a new catalog format to offer smaller sets.

## Decision

Replace Snow and Snowfield's catch-all CLI Brewfile with six small sets:
everyday terminal, shell workflow, Git and code hosting, shell scripting,
data files, and system checks. Offer chezmoi on its own because managing
dotfiles is a separate choice. Keep `fonts.Brewfile` and offer three Nerd
Fonts: FiraCode, 0xProto, and CaskaydiaMono. The other fonts remain
available as individual Homebrew casks.

Use official Homebrew formulae with Linux bottles and official font casks.
Use plain Brewfiles with a description on the first line, without taps,
Ruby logic, or setup commands. Leave Floe's separate bundle and the Bold
Brew launcher unchanged.

## Consequences

Snow and Snowfield users can choose a set without installing unrelated sets.
ChairLift still installs each selected file as a whole, and users can use
Homebrew to install single packages. An image update changes what is offered
but does not add or remove installed packages or edit shell or dotfile
configuration. Commands and docs must discover the files on the running
image rather than assume the old CLI filename exists.

## Alternatives considered

- **Keep the old bundle as a compatibility alias:** ChairLift would show
  it as an extra install choice, reintroducing the catch-all and overlap.
- **Ship catalog metadata and tool-by-tool setup:** that would require a
  different ChairLift contract. This change works with the shipped contract.

## References

- Shapes: [Installed tools and boundaries](../integration-contracts.md#installed-tools-and-boundaries).
