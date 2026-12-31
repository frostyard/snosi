# 0074 — Isolate the OS download store

- **Status:** Accepted
- **Date:** 2026-12-31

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

Persist a transfer-in-progress marker before touching the private store.
Only clear it after syncing the store on successful completion or a normal
pull error. If it survives an interruption or a failed import, unmount any
leftover mounts inside the private cache, discard it and download again.
Do not inspect or repair layers in the shared store. Retire only the legacy
OS tag for the image being fetched, without force or parent-image pruning.
When an image is in use, try to remove just its tag, not the image.

## Consequences

The first transfer to the private store is cold. If the legacy copy can't
be reclaimed or shares data with another image or container, that space
stays allocated. The private download store is not the composefs deployment
repository or bootc's experimental unified store. The reset does not target
anything used to boot an ordinary composefs deployment.

Unwrapped bootc does not get the private store or its preflight. A local
`containers-storage` spec will no longer find the retired OS tag in the
ordinary store on a successful migration. If retirement fails (for example
because the old store can't be opened), bare bootc can still see that store
and its errors or stale tag. A registry spec continues to use bootc's
registry path. Recovery starts only after booting an image with this code.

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
