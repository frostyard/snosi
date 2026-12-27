# 0047 — Restart incusd when a refresh changes it

- **Status:** Accepted
- **Date:** 2026-12-27

## Context

A sysext refresh replaces `/usr/incus/bin/incusd` under the running daemon.
incusd runs that path again as `incusd forkexec` for every `incus exec`. In a
VM, after a refresh from Incus 7.7 to 7.8, the 7.7 daemon called the 7.8
binary and every `incus exec` into a container failed until `incus.service`
was restarted. A restart leaves the instances running. Restarting
`incus.socket` or `incus-startup.service` stops them.

[ADR-0026](0026-sysexts-with-system-units-reload-the-manager.md) reloads PID 1
after a refresh, but a reload restarts no running daemon. updex restarts no
units itself (updex ADR-0019). The fix must also work on a published base
image that is older than the fix.

systemd-sysext 262, which the published images ship, reads
`EXTENSION_RESTART_UNITS=` from the extensions it has just merged. It restarts
those units after every merge and refresh, also when nothing changed, also when
they are stopped, and it waits for them. This includes the merge at boot.

## Decision

The incus extension sets
`EXTENSION_RESTART_UNITS=incus-restart-if-changed.service`. That unit is a
oneshot in the same extension, so the trigger arrives with the new Incus. Its
script compares the content of the binary that the main process of
`incus.service` runs (`/proc/<pid>/exe`) with the merged one:

- `incus.service` has no main process, or its main process is not incusd: do
  nothing.
- The content is the same: do nothing.
- It differs: `systemctl --no-block try-restart incus.service`, and nothing else.

The unit has `DefaultDependencies=no` and no ordering after another unit,
because the boot merge waits for it before `sysinit.target`. incusd does not
run at that point, so the boot merge never restarts it. The update timer does
not refresh, so it does not reach the unit.

## Consequences

- `incus exec` works again after a refresh to another version, without a command
  from the user.
- The restart ends running `incus exec` sessions and image downloads. incusd
  waits up to `core.shutdown_timeout` (5 minutes by default) for operations it
  cannot cancel, and refuses most new requests until it is back. Instances keep
  running.
- A new Incus version upgrades its database when it first starts, and an older
  incusd then refuses to start (seen from 7.8 back to 7.7). That now happens at
  the refresh, not at the next restart or boot, so a rollback of the extension
  leaves incusd down until the newer version is merged again.
- The refresh returns before the restart is complete.
- A base image with a systemd older than 262 ignores the key: the user restarts
  `incus.service` by hand, as before.
- A rollback to an extension without the key does not restart incusd either.
- `incus-user.service` and `incus-lxcfs.service` keep their old binaries until
  they restart. Restarting lxcfs breaks running containers.

## Alternatives considered

- **Name `incus.service` in `EXTENSION_RESTART_UNITS=`:** it would restart
  incusd on every refresh, also for another sysext, start it when it is stopped,
  and hang the boot merge.
- **An `Upholds=` oneshot:** with `RemainAfterExit=yes` it runs once per boot and
  misses the second update; without it systemd starts it again and again.
- **A unit in the base image, or a restart in updex:** neither reaches a user
  whose base image is not updated.

## References

- Shapes: [design/sysexts.md](../design/sysexts.md) ("When a sysext update takes
  effect")
- Builds on: [ADR-0026](0026-sysexts-with-system-units-reload-the-manager.md),
  [updex ADR-0019](https://github.com/frostyard/updex/blob/main/docs/adr/0019-apply-merged-sysusers-and-tmpfiles-on-a-live-refresh.md)
- Guarded by: [`test/incus-restart-if-changed-test.sh`](../../test/incus-restart-if-changed-test.sh)
