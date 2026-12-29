# 0055 — Wait for DRM before the first Snow splash

- **Status:** Proposed
- **Date:** 2026-12-29

## Context

[ADR-0033](0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md)
sealed `splash quiet` for products that ship Plymouth but left Snow and
Snowfield's bounded DRM and framebuffer-console wait on the real root only.
A cached trixie Snow initramfs contained the Snow theme, Plymouth's DRM
renderer and the enabled `plymouth-start.service`, but not the wait drop-in.
That left the first Plymouth start free to race graphics discovery or the
console handoff before switch-root. The missing drop-in is confirmed; it
does not establish why the fresh-install rehearsal showed no splash.

## Decision

On trixie and forky, include the existing `10-wait-drm.conf` drop-in for
`plymouth-start.service` in the Snow and Snowfield initramfs. Use dracut's
`install_items` in `45-plymouth-wait-drm.conf` to copy the same file that ships
on the real root. The two waits are unchanged: up to ten seconds each for
`/dev/dri/card0` and `/dev/fb0`, with failure nonfatal to service startup.

Amend only ADR-0033's real-root-only placement. Leave the sealed command
line, serial console policy, Plymouth password agent and root unlock policy
unchanged. Sundog still has no such wait; Floe still has no Plymouth.

## Consequences

- The first Plymouth start can wait for graphics readiness. Missing or slow
  devices can delay service startup, including when the service runs in text
  mode. A skipped service does not run either wait.
- `test/bootc-secure-artifact-test.sh` requires the embedded drop-in for the
  two Snow products. Its fixtures check the validator, not boot behavior.
- A fresh-install check still needs to show the splash on a graphical VM,
  successful manual unlock with and without splash, and working serial or
  headless fallback. This change does not establish those results.

## Alternatives considered

- **Leave the wait on the real root only:** it cannot order the initramfs
  instance of `plymouth-start.service`.
- **Change console arguments:** that would not fix the missing drop-in and
  could move the passphrase prompt away from a serial operator.

## References

- Shapes: [build pipeline](../design/build-pipeline.md).
- Amends: [ADR-0033](0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md)
  (placement of the Snow and Snowfield DRM/fbcon wait only).
