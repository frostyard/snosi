# 0047 — Restart incusd when a refresh changes it

- **Status:** Accepted
- **Date:** 2026-12-27

## Context

A sysext refresh replaces `/usr/incus/bin/incusd` under the running daemon.
incusd runs that path again as `incusd forkexec` for every `incus exec`. After
a refresh from Incus 7.7 to 7.8, the 7.7 daemon calls the 7.8 binary and
`incus exec` into a container fails until `incus.service` is restarted. This
was reproduced with real Incus in a container that runs systemd 262.2, not in a
VM: the published 7.7 extension, refreshed to a test extension with the 7.8
binaries and without this fix, gave `Failed to retrieve PID of executing child
process`. A restart leaves the instances running. Restarting
`incus.socket` or `incus-startup.service` stops them.

[ADR-0026](0026-sysexts-with-system-units-reload-the-manager.md) reloads PID 1
after a refresh, but a reload restarts no running daemon. updex restarts no
units itself (updex ADR-0019). The fix must also work on a published base
image that is older than the fix.

systemd-sysext 262, which the published images ship, reads
`EXTENSION_RESTART_UNITS=` from the extensions it has just merged, restarts
those units, also when they are stopped, and waits for them:

- **Merge:** it does this after the merge, also at boot.
- **Refresh, the set of extensions changed:** it does this for every merged
  extension that sets the key, not only for the one that changed.
- **Refresh, the set did not change:** it skips the refresh and restarts
  nothing, unless `--always-refresh=yes` forces the refresh.
- **`--no-reload`:** it restarts nothing, whether the set changed or not.

A live updex refresh runs `systemd-sysext refresh --no-reload` first and
`systemd-sysext refresh --always-refresh=yes` last. The first merges the new set
and restarts nothing. The last is forced, so each live updex refresh restarts
the named units once, also when nothing changed.

## Decision

The incus extension sets
`EXTENSION_RESTART_UNITS=incus-restart-if-changed.service`. That unit is a
oneshot in the same extension, so the trigger arrives with the new Incus. Its
script compares the content of the binary that the main process of
`incus.service` runs (`/proc/<pid>/exe`) with the merged one:

- `incus.service` is not `active`: do nothing. A stopped service stays stopped,
  and one that is starting is not restarted: it is `activating` until
  `incusd waitready` returns.
- Its main process does not run the incusd binary: do nothing. The link
  `/proc/<pid>/exe` tells, not the process name: the shell wrapper that starts
  incusd is also called `incusd`.
- The content is the same: do nothing.
- It differs: `systemctl --no-block try-restart incus.service`, and nothing else.

The unit has `DefaultDependencies=no` and no ordering after another unit,
because the boot merge waits for it before `sysinit.target`. incusd does not
run at that point, so the boot merge never restarts it. The update timer
downloads, verifies and links a new revision for the next boot. It does not
refresh, so it does not run the unit.

## Consequences

- `incus exec` works again after a refresh to another version, without a command
  from the user.
- The restart ends running `incus exec` sessions and image downloads. incusd
  waits for operations it cannot cancel as long as `core.shutdown_timeout`
  allows (5 minutes by default), and `TimeoutStopSec=330s` in `incus.service`
  limits the stop as well. It refuses most new requests until it is back.
  Instances keep running.
- The refresh returns before the restart is complete.
- A refresh to another version that lands while `incus.service` is starting does
  not restart it. If the old incusd already runs by then, it stays, and
  `incus exec` into a container can fail, until `incus.service` next restarts. The
  next live updex refresh also restarts it, because it compares again. If the
  wrapper has not started incusd yet, the new one starts.
- A base image with a systemd older than 262 ignores the key: the user restarts
  `incus.service` by hand, as before.
- `incus-user.service` and `incus-lxcfs.service` keep their old binaries until
  they restart. Restarting lxcfs breaks running containers.

### Known limits

- **One extra restart is possible.** The script reads the state of
  `incus.service`, compares the binaries, and then queues the restart. These are
  separate steps. If the service was active at the first step and starts again
  while the script compares, the `try-restart` can restart a daemon that is only
  just starting. That is one restart too many: nothing repeats it.
- **A rollback from 7.8 to 7.7 takes the Incus API down.** Incus 7.8 upgrades the
  database when it first starts, and 7.7 refuses to start on it. To go back to
  7.7, restore the Incus database from before the update; without that copy,
  only 7.8 works. When the API goes down depends on the 7.7 extension, because
  systemd-sysext reads the key from the extension it merges:
  - **7.7 with this change (revision 8):** at once, because the refresh restarts
    `incus.service`.
  - **7.7 published before this change (revision 7 and older):** it has no key,
    so the refresh restarts nothing and the 7.8 daemon keeps running. 7.7 fails
    when `incus.service` next starts, at a restart or a boot.

  The database failure was reproduced in the same container: with the published
  7.7 merged again after 7.8 had run, a `systemctl restart incus.service` by hand
  failed with `schema version '78' is more recent than expected '77'`. The
  revision 8 case follows from the key and was not run, and neither was restoring
  the database.

## Alternatives considered

- **Name `incus.service` in `EXTENSION_RESTART_UNITS=`:** it would restart
  incusd on every live updex refresh, also for another sysext, start it when it
  is stopped, and hang the boot merge.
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
