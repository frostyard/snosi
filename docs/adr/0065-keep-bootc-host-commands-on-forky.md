# 0065 — Keep bootc host commands on Forky

- **Status:** Proposed
- **Date:** 2026-12-29

## Context

Trixie Snow, Snowfield, Floe and Sundog ship `script` and `renice` from
`bsdutils`, and `nmtui` from `network-manager`. Forky no longer installs
`bsdutils` as an essential package, and its `network-manager` recommends
rather than includes the separate `network-manager-tui`. The images do not
install recommends. Switching suites should not take away terminal recording,
process-priority adjustment or the network menu used from a console.

## Decision

Select `bsdutils` and `network-manager-tui` alongside `util-linux-extra` in the
Forky-only fragment shared by the four finished bootc products. Extend its
finalize check to verify the executables, following symlinks in the built root.
Trixie, the base build inputs, sysexts and the installer keep their existing
package selections.

## Consequences

`nmtui` uses the NetworkManager service already on the image. The explicit
package selections also restore the other tools shipped in those two packages.
If Debian moves any checked executable again, the build stops rather than
shipping an image without it. The build check does not exercise the live
network menu or choose a terminal for GNOME menu entries.

## Alternatives considered

- **Restore every package that disappeared on Forky:** adds unrelated payload.
  The Docker and Tailscale add-ons already bring their own firewall commands on
  Forky, and installer build tooling supplies `cpio` where it uses it.
- **Enable Debian recommends:** pulls packages unrelated to the missing commands
  and lets future recommendation changes silently change the images.

## References

- Shapes: [Build pipeline](../design/build-pipeline.md#suite-specific-content)
- Builds on: [ADR-0037](0037-build-forky-as-a-second-suite.md),
  [the Forky group-switching fix](https://github.com/frostyard/snosi/pull/1566)
