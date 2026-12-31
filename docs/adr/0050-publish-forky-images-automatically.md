# 0050 — Publish forky images automatically beside trixie

- **Status:** Accepted; amended by [ADR-0051](0051-move-the-forky-tag-automatically.md) (a publish run moves `:forky`, the notice reads those moves, and publish and promote share a group) and [ADR-0066](0066-build-only-what-a-change-needs-in-ci.md) (an outdated job also ends before the build and the packaging); further amended by [ADR-0076](0076-advance-forky-without-waiting-for-main.md) (coalesce pending automatic runs and check published ancestry before the push)
- **Date:** 2026-12-28

## Context

[ADR-0038](0038-publish-signed-forky-test-images.md) and
[ADR-0039](0039-publish-forky-test-images-of-every-product.md) let
`.github/workflows/forky-publish.yml` publish signed forky images of 1 product
per manual dispatch. On 2026-12-28 the newest forky image of Snow, Snowfield and
Sundog was from 2026-11-17, and that of Floe from 2026-11-28.

The maintainer decided on 2026-12-28 to publish forky images alongside trixie.
Trixie stays the default.

## Decision

`forky-publish.yml` stays a separate workflow and also starts by itself, from
main only:

- on a push that starts `build-images.yml`. The push filter ignores no path that
  starts `build-images.yml`; a change to `forky-publish.yml` alone also starts
  it, though not `build-images.yml`;
- on a daily schedule at 10:30 UTC, because Debian testing changes without us.

An automatic run selects all 4 products, each in its own matrix job with
`fail-fast: false`, so a failed product does not cancel the others. A manual
dispatch selects 1 product.

**Who can start a publication.** A merge to main can now start a signed
publication, as it can for trixie, without `actions: write`. A manual dispatch
still needs `actions: write`. The workflow does not take the `build` repository
dispatch that `build-images.yml` takes, because a token with only
`contents: write` can send one without any change to main. A `workflow_run`
trigger on `build-images.yml` would open the same way in 2 steps.

**Trixie.** No trixie job needs a forky job, and the 2 workflows share no
concurrency group. They share the organisation's limit on parallel jobs, so a
trixie job can wait until a forky job ends. An automatic run builds at most 2
products at a time (`max-parallel: 2`). Building and packaging, the 2 long steps
before the push, have a limit of 45 minutes each, and the job has one of 2 hours.

**The head of main.** The step before the push reads the head of main. When that
is not the commit of the run, the push and the steps that need it are skipped.
When the head cannot be read, the job fails before the push. The `select` job
reads the head too, and selects no product when the commit is already not the
head. GitHub runs an old run again with the workflow of its own commit, so a run
from before this decision has no such check. A promotion dispatch does not publish, and neither check applies to
it.

**Queues.** The concurrency group of
[ADR-0041](0041-queue-forky-publish-dispatches-per-product-and-mode.md) moves
from the workflow to each writing job, because 1 automatic run holds all 4
products. It stays per product and per mode. The automatic runs take turns in a
group of the whole workflow, and so do the promotions of 1 product. Every group
has `cancel-in-progress: false`, because a cancel after the push can leave an
immutable tag with no signature, and `queue: max`, so that a new run does not
replace the one that waits.

**`:forky` does not move.** `:forky` still moves only by the dispatch of
[ADR-0040](0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md).

**Notice.** The `forky-freshness` job of `nightly-compliance.yml` fails when, for
a product, no automatic run has passed its last signature check in the last 3
days. It goes by the time at which that step ended. A manual dispatch does not
count.

## Consequences

- Every commit on main counts for the check, also 1 that starts no run, such as
  a change of the documentation. When it lands during a build,
  before the check, that image is not published.
- A commit that reaches main after the check does not stop the push.
- GitHub does not promise the order of 2 waiting promotions. Wait until a
  promotion has ended before the next one of the same product.
- No publication time is guaranteed: runs wait for runners, main can move on
  during a build, and GitHub can delay or drop a scheduled run. That holds for
  `nightly-compliance.yml` too.
- The job limit of 2 hours can end a job between push and signature.
- The checks before and after the push do not boot the image.
- The production key signs forky images without a person starting each run, and
  the strict update policy of a machine accepts that key.
- On 2026-11-17 the build job of a product took 24 to 50 minutes.
- The next automatic run starts only when all jobs of the one before have ended.

## Alternatives considered

- **A forky matrix in `build-images.yml`:** its `release` job waits for every
  `secure-build` job, and a new push cancels the whole run. Forky could then
  delay trixie's release.
- **GitHub's normal queue, where the last arrival replaces the waiting run:**
  the order of arrival is not the order of commits.
- **1 forky build at a time:** holds 1 runner instead of 2, but a run takes
  longer.
- **All 4 at the same time:** holds 4 runners.
- **Compare a run with the other runs, or its commit with theirs:** can let a
  commit publish that only a documentation change followed, but needs more
  rules.
- **`cancel-in-progress: true`:** saves the rest of an outdated build, but can
  cancel between push and signature.
- **A build job and a push job with different cancel rules:** passes the image
  between 2 jobs and gives up the step parity with `secure-build`.
- **An automatic issue for the notice:** needs `issues: write` and a rule
  against duplicates.

## References

- Amends: [ADR-0038](0038-publish-signed-forky-test-images.md) (dispatch only),
  [ADR-0039](0039-publish-forky-test-images-of-every-product.md) (1 product
  per run), [ADR-0041](0041-queue-forky-publish-dispatches-per-product-and-mode.md)
  (the workflow-level group).
- Builds on: [ADR-0037](0037-build-forky-as-a-second-suite.md).
- Shapes: [CI/CD](../design/ci-cd.md), [testing](../design/testing.md).
- Enforced by: `test/forky-publish-workflow-test.py`.
