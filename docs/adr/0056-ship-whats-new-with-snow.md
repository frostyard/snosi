# 0056 — Ship What’s new with Snow

- **Status:** Accepted
- **Date:** 2026-12-29

## Context

Snow’s GitHub releases list changed packages but miss changes to the desktop
or image configuration. An offline computer cannot use the release page to
find out what is in its installed image, especially on Forky or after a
rollback.

## Decision

Keep short, user-facing notes in the repository, using the same fragments
and advisory check as ChairLift and Frostmail. Split the notes into both,
Trixie-only and Forky-only streams. Put the last 90 days of applicable notes
in each Snow and Snowfield image. The existing GitHub release job uses the
same source for its sentences, highlights key package changes, folds the full
package diff and attaches the 90-day JSON for all three streams.

## Consequences

- The machine can read its own notes offline. The notes are covered by the
  image signature without a new service, key or data collection.
- Image and release generation need full Git history. A note’s timestamp is
  when the change landed, not when the machine updated.
- Maintainers write the user-facing sentences. Where there is no note, the
  release may still show package changes; it does not infer security fixes.
- Installed images do not show these notes in ChairLift yet. Forky still
  has no separate GitHub release; the public JSON labels its notes by suite.

## Alternatives considered

- **Feed only:** requires internet access and separate matching to the
  installed image. It would be easy to show notes for the wrong deployment.
- **Package diff only:** cannot describe a configuration or desktop fix that
  did not change the package inventory.

## References

- Shapes: [Snow What’s new](../design/ci-cd.md#snow-whats-new) and
  [changelog fragments](../../changelog.d/README.md).
- Builds on: [ADR-0008](0008-digest-first-release-latest-is-promotion.md)
  (publication and release identity stay unchanged).
