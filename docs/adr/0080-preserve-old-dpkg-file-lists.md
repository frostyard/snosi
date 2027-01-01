# 0080 — Preserve old dpkg file lists when linking the deployment lists

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

The product `apt.conf` directory rule for `info` sorted before the
`dpkg.conf` link in [ADR-0021](0021-query-deployment-package-metadata.md).
The conflicting rules left a real directory on updated Snow. Switching
straight to `L+` would discard that directory, including any local additions.

## Decision

Put dpkg paths in `dpkg.conf` only. Before boot tmpfiles, rename an existing
real `info` directory into a private backup under `/var/lib/dpkg` without
copying or deleting its contents. Use a non-replacing `L` rule for `info`
so a failed or skipped migration cannot remove the directory. Keep the
other identity links and administrator-state paths from ADR-0021 unchanged.
Seed the `info` link in the finished image after snapshotting the build
database, so the factory file lists need not be migrated on first boot.

## Consequences

The backup is not used for active package queries and is not purged by the
migration. The extra space is a deliberate trade-off for retaining anything
locally added alongside the stale image lists.

## Alternatives considered

- **Only drop the duplicate `d` rule:** the existing `L+` rule would then
  take effect, but it can remove populated directories.

## References

- Shapes: [deployment package metadata](../design/build-pipeline.md#deployment-package-metadata)
- Amends: [ADR-0021](0021-query-deployment-package-metadata.md) for `info` only
