# 0050 — Publish forky images automatically beside trixie

- **Status:** Accepted; amended by [ADR-0051](0051-move-the-forky-tag-automatically.md) (a publish run moves `:forky`, the notice reads those moves, and publish and promote share a group)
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

- on each push that `build-images.yml` builds. The push filter ignores nothing
  that `build-images.yml` builds on;
- once a day, scheduled for 10:30 UTC, because Debian testing changes without
  us.

An automatic run publishes all 4 products, each in its own matrix job with
`fail-fast: false`: without it, 1 failed product would cancel the others,
perhaps between push and signature. A manual dispatch still publishes 1
product.

**Who can start a publication.** Nobody new. A manual dispatch needs
`actions: write`. The workflow does not take the `build` repository dispatch
that `build-images.yml` takes, because a token with only `contents: write` can
send one. A `workflow_run` trigger on `build-images.yml` would open the same
way in 2 steps. A new Frostyard package therefore reaches the forky images with
the next push or daily run, or with a manual dispatch.

**Trixie.** No trixie job needs a forky job, and the 2 workflows share no
concurrency group. A forky failure is a red run of the forky workflow only.
They do share the organisation's limit on parallel jobs (60 on the plan of
2026-12-28). Forky holds at most 4 of these at a time for its builds, 1 for
each product. Building and packaging, the 2 long steps before the push, stop
after 45 minutes each, and a job after 2 hours. So forky cannot stop trixie,
but when the limit is reached a trixie job can wait until a forky job, or any
other job of the organisation, ends.

**Superseded runs.** The concurrency group of
[ADR-0041](0041-queue-forky-publish-dispatches-per-product-and-mode.md) moves
from the workflow to each writing job, because 1 automatic run holds all 4
products. It stays per product and per mode, with `cancel-in-progress: false`.
A build that has started finishes. GitHub cannot limit a cancel to the steps
before the push, and a cancel after the push can leave an immutable tag with no
signature.

GitHub's normal queue keeps 1 waiting job and replaces it in the order of
arrival. An older commit that arrives late, for example by a rerun, would then
push out a newer one. So every group has `queue: max`, which replaces nothing,
and the automatic runs take turns in a group of the whole workflow. When the
turn of a run comes, its `select` job looks for another automatic run that has
not finished and whose commit contains its own commit, or that is a later run
of the same commit. If there is one, the run is superseded: it selects no
product and ends. An error in this check builds.

**`:forky` does not move.** An automatic run writes only new immutable
`forky-<14 digits>` tags. `:forky` still moves only by the dispatch of
[ADR-0040](0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md).

**Notice.** The `forky-freshness` job of `nightly-compliance.yml` fails when an
automatic run has not published each product in the last 3 days. It reads the
publish jobs and the time at which they finished, not the registry: a tag
exists after its push even if its signature or validation failed later. A
manual dispatch does not count.

## Consequences

- A forky fix on main normally reaches a published image after 1 build, or
  after 2 when a build is already running. A break in Debian testing normally
  shows in the next daily run. Neither has a guaranteed time: runs wait for
  runners, a run that is superseded leaves its work to a newer one, and GitHub
  can delay or drop a scheduled run. What a maintainer can rely on is the
  notice, which has the same limit: `nightly-compliance.yml` is scheduled too,
  so a missing nightly run is itself a sign.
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
  2026-11-17).
- A dispatch waits behind a build of the same product and is never replaced,
  so the 1-waiting-run limit of ADR-0041 is gone.
- The next automatic run starts only when all 4 products of the one before
  have finished.

## Alternatives considered

- **A forky matrix in `build-images.yml`:** its `release` job needs every
  `secure-build` job, and 1 concurrency group cancels the whole run. Forky
  could then stop or delay trixie.
- **GitHub's normal queue, where the last arrival replaces the waiting run:**
  no check to maintain, but the order of arrival is not the order of commits.
- **1 forky build at a time:** holds 1 runner instead of 4, but a run of 4
  products then takes about 2.5 hours, longer than the time between merges on
  many days.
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
