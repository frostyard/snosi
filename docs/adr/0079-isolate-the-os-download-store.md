# 0079 — Isolate the OS download store

- **Status:** Accepted
- **Date:** 2026-12-31
- **Amended by:** [ADR-0086](0086-keep-finished-downloads-after-a-space-refusal.md) exempts the stager's normal disk-space refusals from the failed-import reset.

## Context

The OS updater used the rootful Podman store as a transfer cache. An
interrupted download can leave that cache unusable. Repairing the shared
store could delete workload images or affect containers; even pruning there
is broader than the updater needs.

## Decision

The stager (including the updater's Varlink service) and `snosi-stream` use
an update-only overlay store. Their strict signature policy and bootc's
followed product and stream are unchanged. Only the local bootc import gets
the private storage profile; Podman used for the transfer, inventory capture
and pruning gets the same profile. Both entry points hold
`/run/snosi/update-stage.lock` for the whole operation.

Before attempting a pull, persist a transfer-in-progress marker. The stager
first checks the registry manifest without downloading layers; if it
matches the booted digest, skip the pull and leave the marker alone. This
comparison cannot authorize staging or unlocking. An inconclusive lookup
falls back to the marked, signed pull.

Sync the store before clearing the marker on success, on a normal pull
error or on a managed SIGTERM stop after the foreground pull exits. Before
reusing the store, unmount any leftover private mounts. If a marker remains
(for example after a hard cut, a failed import or writeback, or a stop that
times out), discard the cache before the next pull. Do not inspect or repair
layers in the shared store. Retire only the legacy OS tag for the followed
or target product stream, without force or parent-image pruning. When an image is in
use, try to remove just its tag, not the image.

## Consequences

The first transfer to the private store is cold. If the legacy copy can't
be reclaimed or shares data with another image or container, that space
stays allocated. The private download store is not the composefs deployment
repository or bootc's experimental unified store. The reset does not target
anything used to boot an ordinary composefs deployment.

Stopping a pull normally avoids discarding completed layers solely because
of the restart. Writeback persists what Podman wrote; it does not prove that
terminating Podman in every phase leaves logically consistent storage.

A failed import or a failure to capture the required package list leaves
the marker in place. The next pull drops the cache and downloads the entire
image again. If the failure persists,
each eligible hourly timer run that still needs the image pays that cost;
Snow and Snowfield defer scheduled runs on metered networks ([ADR-0075]).

Unwrapped bootc does not get the private store or its preflight. After
successful migration of a `containers-storage` spec, while the retired OS
tag remains absent from the default store, a hand-run `bootc upgrade` fails
with “does not resolve to an image ID” and stages nothing. If tag retirement
fails, bare bootc can still hit the old store's errors or see a stale tag.
A registry spec still uses bootc's registry path. Recovery starts only after
booting an image with this code.

## Alternatives considered

- **Repair the shared Podman store:** a damaged record can belong to a
  workload; the update path has no mandate to remove it.
- **Inspect the layer index or run a full checker:** presence of directories
  doesn't show that their contents survived an interrupted write. A complete
  check can also scale with stored image bytes.

## References

- Shapes: [bootc status and update state](../integration-contracts.md#bootc-status-and-update-state)
- Builds on: [ADR-0025](0025-scope-strict-container-policy-to-bootc-updates.md),
  [ADR-0042](0042-switch-the-bootc-stream-with-snosi-stream.md)

[ADR-0075]: 0075-defer-scheduled-updates-on-metered-connections.md
