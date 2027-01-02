# 0086 — Keep finished downloads after a space refusal

- **Status:** Proposed
- **Date:** 2027-01-02

## Context

On published Trixie Snow, Podman finished a signed pull, but bootc refused
staging for lack of space. The stager left `download-in-progress`, so the
next attempt discarded the finished download as if it were interrupted.

## Decision

After the signed pull and package capture, when the stage command returns
with `disk_space` and an ordinary failure status (less than 126), sync the
private store and clear the marker using the existing transfer completion
path. Return the staging failure. Do not clear the marker for other import
failures or signal exits. `snosi-stream` is unchanged.

## Consequences

A retry can reuse the download but still checks its signature. The cache
takes up disk space while the user makes room to stage the update. The
Trixie VM kept about 7 GB for the image tested.

## Alternatives considered

- **Reset after every failed import:** the next attempt would download the
  same image again even if it still could not be staged.

## References

- Shapes: [bootc status and update state](../integration-contracts.md#bootc-status-and-update-state)
- Amends: [ADR-0079](0079-isolate-the-os-download-store.md) for the stager's normal disk-space refusal only.
