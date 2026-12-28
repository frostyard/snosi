# 0054 — Serve system image updates over Varlink

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

`bootc-update-stage` needs root. ChairLift runs as a normal user and starts it
through `pkexec`, so it gets output text and an exit status, and the permission
is for a program, not for an operation.

updex already serves extension updates this way: a socket for every user, one
process per connection, and a polkit question before anything happens
([updex ADR-0025](https://github.com/frostyard/updex/blob/main/docs/adr/0025-serve-extension-updates-over-varlink.md)).
updex 2.7.0 adds the hidden command `updex system-image-server`, which does the
same for the stager and leaves the units, the policy and the contract to snosi
([updex ADR-0027](https://github.com/frostyard/updex/blob/main/docs/adr/0027-run-the-system-image-stager-over-varlink.md)).
bootc 1.17.5 has no Varlink interface.

## Decision

Base ships the interface `org.frostyard.SystemImage` with one method,
`Upgrade`. The contract is
[specs/system-image-varlink.md](../specs/system-image-varlink.md).

- **The stager stays the only updater.** The service runs
  `/usr/libexec/bootc-update-stage` unchanged. The policy, the lock and the
  digest checks stay there, and the timer keeps working as before.
- **`snosi-system-image.socket` starts at boot** through a link in
  `/usr/lib/systemd/system/sockets.target.wants`, like updex's socket. It has no
  `[Install]` section, so presets and `/etc` are not involved. Every user may
  connect. The socket and the service have the stager's composefs condition.
- **Two polkit actions.** `upgrade` asks for an administrator, and an active
  local session keeps the permission for a few minutes. `roll-back` always asks.
  No method uses `roll-back` yet; it exists now so that the two permissions are
  separate from the start.
- **No time limit and no sandbox.** A download may take hours. podman and bootc
  have not been tested with any sandbox option.
- **Every image needs `frostyard-updex` 2.7.0 or later.** The package stays the
  newest APT version at build time.
  `shared/outformat/image/finalize/system-image-server.chroot` fails the build
  of an image with an older one, or with one that no longer has the command.

The service can go when bootc has a system socket with authorization that can
pull our images under our policy.

## Consequences

- A program can ask for an update without root code of its own, and gets steps
  and the result of its own run. ChairLift still uses `pkexec` until it changes.
- Every local user can start a root process that parses one message of at most
  64 KiB. At most 16 connections per user and 64 in total are open.
- A run that hangs holds the stager's lock, and the timer is then `busy` too,
  until an administrator stops `snosi-system-image@*.service`.
- When the client leaves after the start, the run continues, and nobody gets its
  result. The journal and `/run/snosi` remain.
- polkit keeps an `upgrade` permission for the calling process. A program that
  stays open can start another update in that time without a question.
- An updex release that drops or renames the command stops image builds.

## Alternatives considered

- **Start `bootc-update-stage.service` through systemd:** the caller gets no
  steps and no result of its run, and polkit's `manage-units` permission covers
  every unit.
- **A program in snosi:** Go would copy updex's peer, polkit and message code,
  and Bash cannot get the caller's pidfd.
- **A preset instead of the link:** it adds state in `/etc` for a socket that
  does nothing until somebody connects.
- **Pin the updex version in the package list:** the list takes an
  exact version, not a minimum, and each updex release would then need a pull
  request here.

## References

- Shapes: [specs/system-image-varlink.md](../specs/system-image-varlink.md),
  [design/build-pipeline.md](../design/build-pipeline.md#runtime-update-and-policy)
- Builds on: [ADR-0025](0025-scope-strict-container-policy-to-bootc-updates.md)
  (the stager's policy),
  [ADR-0002](0002-ship-no-enablement-symlinks-in-etc.md)
- Guarded by: [`test/system-image-socket-test.sh`](../../test/system-image-socket-test.sh)
