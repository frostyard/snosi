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

**Who can start a publication.** A merge to main now starts a signed
publication, as it does for trixie. So a token with `contents: write` that can
merge an approved change can start one, without `actions: write`. A manual
dispatch still needs `actions: write`. The workflow does not take the `build`
repository dispatch that `build-images.yml` takes, because a token with only
`contents: write` can send one without any change to main. A `workflow_run`
trigger on `build-images.yml` would open the same way in 2 steps. A new
Frostyard package therefore reaches the forky images with the next push or
daily run, or with a manual dispatch.

**Trixie.** No trixie job needs a forky job, and the 2 workflows share no
concurrency group. A forky failure is a red run of the forky workflow only.
They use the same pool of GitHub-hosted runners and share the organisation's
limit on parallel jobs (60 on the plan of 2026-12-28). An automatic run builds
at most 2 products at a time (`max-parallel: 2`). Building and packaging, the 2
long steps before the push, stop after 45 minutes each, and a job after 2 hours.
This bounds the delay but does not remove it: when the limit is reached, a
trixie job can wait until a forky job, or any other job of the organisation,
ends. A manual dispatch adds 1 more build.

**Only the head of main publishes.** Immediately before the push, the job reads
the head of main. When that is no longer the commit of the run, the job pushes
nothing and says so in the run summary. This 1 rule covers a delayed run, an
old run that is run again and a commit that a newer one replaced, without
looking at other runs. When the head cannot be read, the job fails and nothing
is published. The `select` job reads the head too, so that a run that is
already too old builds nothing.

**Queues.** The concurrency group of
[ADR-0041](0041-queue-forky-publish-dispatches-per-product-and-mode.md) moves
from the workflow to each writing job, because 1 automatic run holds all 4
products. It stays per product and per mode, with `cancel-in-progress: false`.
A build that has started finishes. GitHub cannot limit a cancel to the steps
before the push, and a cancel after the push can leave an immutable tag with no
signature. The automatic runs take turns in a group of the whole workflow, and
so do the promotions of 1 product. Every group has `queue: max`, so GitHub does
not replace a waiting run: it would replace in the order of arrival, and an old
run that is run again could push out the newest one.

**`:forky` does not move.** An automatic run writes only new immutable
`forky-<14 digits>` tags. `:forky` still moves only by the dispatch of
[ADR-0040](0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md).

**Notice.** The `forky-freshness` job of `nightly-compliance.yml` fails when an
automatic run has not published each product in the last 3 days. It reads the
last check of each publish job and the time at which it passed, not the
registry: a tag exists after its push even if its signature or validation failed
later. A job that pushed nothing, because main had moved on, does not count, and
neither does a manual dispatch.

## Consequences

- Every commit on main counts for the rule, also 1 that starts no run, such as
  a change of the documentation. It stops a build that is running, and then the
  next image comes with the next change that builds, with the daily run, or with
  a dispatch. Replayed on the 73 commits of the 3 weeks before 2026-12-28 with
  the push 40 minutes after the start of a job of 55 minutes, each product was
  published 34 to 40 times in 65 automatic runs, with a longest gap of 33 hours.
- A commit that reaches main in the time of the push itself does not stop it.
  Its own run, or the daily run, publishes after it.
- GitHub orders a queue by the time at which a run started to wait, and does not
  promise that this is the order of the dispatches. So wait until a promotion
  has ended before the next one of the same product.
- A forky fix on main normally reaches a published image after 1 or 2 builds. A
  break in Debian testing normally shows in the next daily run. Neither has a
  guaranteed time: runs wait for runners, main can move on during a build, and
  GitHub can delay or drop a scheduled run. What a maintainer can rely on is the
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
- An automatic run uses 2 runners, for 1 to 2 hours in all: each product took
  25 to 50 minutes on 2026-11-17.
- A dispatch waits behind a build of the same product and is not replaced,
  so the 1-waiting-run limit of ADR-0041 is gone.
- The next automatic run starts only when all 4 products of the one before
  have finished.

## Alternatives considered

- **A forky matrix in `build-images.yml`:** its `release` job needs every
  `secure-build` job, and 1 concurrency group cancels the whole run. Forky
  could then stop or delay trixie.
- **GitHub's normal queue, where the last arrival replaces the waiting run:**
  no check to maintain, but the order of arrival is not the order of commits.
- **1 forky build at a time:** holds 1 runner instead of 2, but in the same
  replay the last product was published only 23 times, with a gap of 64 hours.
- **All 4 at the same time:** holds 4 runners, and in the same replay published
  hardly more often.
- **Compare a run with the other runs, or its commit with theirs:** lets a
  commit publish that only a documentation change followed, but needs a rule
  for each order in which runs can arrive, end, be cancelled or be run again.
- **`cancel-in-progress: true`, as `build-images.yml` has:** it saves the rest
  of an outdated build, but can cancel between push and signature.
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
