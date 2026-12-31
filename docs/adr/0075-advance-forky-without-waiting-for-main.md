# 0075 — Advance Forky without waiting for main to go quiet

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

The head-of-main gates in ADR-0050, ADR-0051 and ADR-0066 let new merges
invalidate a build well after it starts. In the 2026-12-31 UTC Actions job
results, Snow's `:forky` moved at 03:32 in [run 52890740798](https://github.com/frostyard/snosi/actions/runs/52890740798)
(`b9843c61`, 44 minutes for all four products) and next moved at 14:11 in
[run 52974174686](https://github.com/frostyard/snosi/actions/runs/52974174686)
(`54ecdb7a`). Some runs pushed nothing; [run 52962246124](https://github.com/frostyard/snosi/actions/runs/52962246124)
(`da20eba7`) did push Snow but did not move its tag. Floe moved more often.
In the 27 runs created that day and visible at the time of the read, 25 were
complete; 9 of those had a successful immutable push for at least one product
and 7 had a successful move. This counts step outcomes, not registry writes
that could have happened before a step failed.

## Decision

A fresh run builds its own main commit. A later merge does not stop that run
from publishing. GitHub keeps only one pending fresh automatic run and may
replace it in arrival order, not commit order. A dispatch or rerun cannot
replace an automatic run. Nothing cancels a started run. Each writing job
still uses the same per-product group with `queue: max`: publish and rollback
take turns from the registry read through the last write. Dispatch one rollback
at a time per product; the queue does not guarantee request order.

Before pushing the immutable tag, resolve `:forky` in GHCR and read its config
by digest. Require its `org.opencontainers.image.source` label to name a
commit of this repository, and check the commit against the candidate in the
full checkout. Publish only if the current commit is a strict ancestor of the
candidate, or the commits are equal and the candidate's 14-digit image version
is newer. Equal-commit builds let Debian updates ship on a quiet day. A newer
or unrelated published commit skips the push; an unreadable tag or config, an
invalid label needed for the decision, or an unknown commit fails the job before
any registry write. A rerun first checks that its commit is still the head of
main, including when only failed jobs are rerun.

After the existing signature, content and attestation checks, move `:forky`
only if `FORKY_HOLD` is empty. The verified `promote=true` dispatch is still the
explicit rollback, regardless of the hold. The next publish compares with the
digest that rollback left in GHCR, not a historically highest revision. Keep
the hold set to prevent that run moving the tag forward.

## Consequences

- With a steady stream of merges, a build that has started can finish and
  move the tag. A pending queue does not grow with the number of merges. Runner
  delays, failed checks and the hold can still delay a move; this is not a
  publication deadline.
- The guarantee relies on using the shared product group for every tag write.
  There is no registry compare-and-swap here; operators must use the dispatch,
  not edit tags directly. If a tag is missing or names an unusable source,
  restore it by dispatch to a retained signed image with a readable source.
- A held build can still publish an eligible immutable tag. The notice still
  counts successful moves, not builds or pushes. Trixie, credentials, signing
  and artifact checks are unchanged.
- GitHub replays the workflow from the original commit. A rerun from before
  this decision still uses that version's guards; prefer a fresh dispatch.

## Alternatives considered

- **Keep the head gate at the push or move:** still starves builds during busy periods.
- **Order by build timestamp alone:** a rerun or a late arrival can build old
  source under a newer timestamp.
- **Cancel a running build when a newer one arrives:** can leave an unsigned tag.

## References

- Amends: [ADR-0050](0050-publish-forky-images-automatically.md),
  [ADR-0051](0051-move-the-forky-tag-automatically.md), and the Forky early-exit
  rule of [ADR-0066](0066-build-only-what-a-change-needs-in-ci.md).
- Builds on: [ADR-0040](0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md).
- Shapes: [CI/CD](../design/ci-cd.md), [testing](../design/testing.md),
  [bootc secure operations](../bootc-secure-operations.md).
- Enforced by: `test/forky-publish-workflow-test.py`.
