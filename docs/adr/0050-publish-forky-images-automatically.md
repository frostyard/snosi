# 0050 — Publish forky images automatically beside trixie

- **Status:** Accepted; amended by [ADR-0051](0051-move-the-forky-tag-automatically.md) (a publish run moves `:forky`, and the notice reads that tag)
- **Date:** 2026-12-28

## Context

[ADR-0038](0038-publish-signed-forky-test-images.md) and
[ADR-0039](0039-publish-forky-test-images-of-every-product.md) let
`.github/workflows/forky-publish.yml` publish signed forky images of 1 product
per manual dispatch. In practice nobody dispatched: on 2026-12-28 the newest
forky image of Snow, Snowfield and Sundog was from 2026-11-17, and that of
Floe from 2026-11-28. In that time Debian testing moved every day and main
fixed forky faults that no published image carried.

The maintainer decided on 2026-12-28 to publish forky images alongside trixie.
Trixie stays the default, and a forky failure must never stop or delay it.

## Decision

`forky-publish.yml` stays a separate workflow and also runs by itself, from
main only:

- on each push that `build-images.yml` builds, and on the `build` repository
  dispatch that it takes. The push filter ignores nothing that
  `build-images.yml` builds on;
- once a day at 10:30 UTC, because Debian testing changes without us.

An automatic run publishes all 4 products, each in its own matrix job with
`fail-fast: false`. A manual dispatch still publishes 1 product.

No trixie job needs a forky job, and the 2 workflows share no concurrency
group. A forky failure is a red run of the forky workflow only.

**Superseded runs.** The concurrency group of
[ADR-0041](0041-queue-forky-publish-dispatches-per-product-and-mode.md) moves
from the workflow to each writing job, because 1 automatic run holds all 4
products. It stays per product and per mode, with `cancel-in-progress: false`.
A newer run replaces a run that still waits, so superseded work stops before
it starts. A build that has started finishes. GitHub cannot limit a cancel to
the steps before the push, and a cancel after the push can leave an immutable
tag with no signature.

**`:forky` does not move.** An automatic run writes only new immutable
`forky-<14 digits>` tags. `:forky` still moves only by the dispatch of
[ADR-0040](0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md).

**Notice.** `nightly-compliance.yml` fails when no automatic run has passed
for all 4 products in the last 3 days. It reads the workflow runs, not the
registry: a tag exists after its push even if its signature or validation
failed later.

## Consequences

- A forky fix on main is in a published image within about 1 hour, and a
  break in Debian testing shows within 1 day.
- Machines that follow `:forky` or `:latest` see no change.
- Whoever switches to a new `forky-<timestamp>` tag by hand gets an image
  that no person and no virtual machine has booted. The checks are those of
  trixie: signature, policy, structure and package checks, no boot.
- These images carry the known forky faults until each fix is on main. On
  2026-12-28 those are: the Logomenu and Hot Edge extensions do not declare
  support for GNOME 51, so GNOME does not load them; `sunshine` and
  `himmelblau` have no forky sysext; Secure Boot, and encryption with the TPM,
  are untested on forky.
- The production key signs forky images without a person starting each run, so
  the strict update policy of a machine accepts them. That was already true of
  a dispatched image; there are now more of them.
- Each run uses 4 more runners, for 25 to 50 minutes each (measured on
  2026-11-17). GitHub's limit on parallel jobs is shared by the organisation:
  trixie waits for a runner only when that limit is reached.
- A dispatch that waits behind a build of the same product can be replaced by
  a newer automatic run, which publishes that product from the same or a newer
  commit.

## Alternatives considered

- **A forky matrix in `build-images.yml`:** its `release` job needs every
  `secure-build` job, and 1 concurrency group cancels the whole run. Forky
  could then stop or delay trixie.
- **`cancel-in-progress: true`, as `build-images.yml` has:** it saves the rest
  of a superseded build, but can cancel between push and signature.
- **A build job and a push job with different cancel rules:** cancels exactly
  before the push, but passes a multi-gigabyte image between 2 jobs and gives
  up the step parity with `secure-build`, which is what keeps the 2 paths the
  same.
- **An automatic issue for the notice:** needs `issues: write` and a rule
  against duplicates. A red nightly run is already how a broken forky
  mechanics build is found.

## References

- Amends: [ADR-0038](0038-publish-signed-forky-test-images.md) (dispatch only),
  [ADR-0039](0039-publish-forky-test-images-of-every-product.md) (1 product
  per run), [ADR-0041](0041-queue-forky-publish-dispatches-per-product-and-mode.md)
  (the workflow-level group).
- Builds on: [ADR-0037](0037-build-forky-as-a-second-suite.md).
- Shapes: [CI/CD](../design/ci-cd.md), [testing](../design/testing.md).
- Enforced by: `test/forky-publish-workflow-test.py`.
