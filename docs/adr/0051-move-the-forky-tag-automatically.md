# 0051 — Move the :forky tag automatically after trixie's checks

- **Status:** Accepted; amended by [ADR-0075](0075-advance-forky-without-waiting-for-main.md) (replace the head-of-main move guard with the pre-push ancestry check)
- **Date:** 2026-12-28

## Context

[ADR-0050](0050-publish-forky-images-automatically.md) publishes forky images
automatically, but `:forky`, the tag that machines follow, moved only by a
dispatch after a lab proof of that digest
([ADR-0040](0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md)).
On 2026-12-28 every `:forky` tag still named an image from 2026-11-17.

The maintainer decided on 2026-12-28 that `:forky` moves automatically, with
the checks that move trixie's `latest`, after 1 test in a virtual machine has
passed. That test comes before the merge of this decision.

## Decision

**The move.** In `forky-publish`, the step `Promote validated digest to forky`
takes the place that `Promote validated digest to latest` has in
`build-images.yml` `secure-build`. It runs only when no step before it failed:
push, signature, strict-policy pull, validation of the pulled image, label and
version checks, signed SBOM, provenance, and the signature check after the
attestation. It moves `:forky` to the digest that this job pushed, with
`promote-forky-image.sh`, which writes no other tag. Each product has its own
job. A dispatch without `promote` publishes and moves the same way.

**The head of main.** The step before the move reads the head of main again.
When that is not the commit of the run, the move is skipped and the image stays
published. When the head cannot be read, the job fails before the move. The
publish and promote jobs of a product share 1 concurrency group.

**No lab proof before each move.** The operator rule of ADR-0040 ends. Trixie
has no such rule for `latest`.

**The way back.** The `promote=true` dispatch stays. The next publish run could
move `:forky` forward again. The variable `FORKY_HOLD` of the `native-build`
environment stops that: a publish job that starts while it has any value does
not move the tag. The `promote=true` dispatch does not read it. To go back, in
this order:

1. Set the hold: give the variable `FORKY_HOLD` of the environment
   `native-build` a value, for example `true`.
2. Promote the earlier image: dispatch `forky-publish.yml` with `promote=true`
   and the good `forky-<timestamp>` tag, once for each affected product.

A publish job that has started may not have seen the hold and can still move the
tag. The promotion waits for that job and writes after it. The variable belongs
to the environment because GitHub documents that environment variables reach the
runner after the job starts, and does not document when a waiting run reads a
repository variable. The hold has not been tried on GitHub yet: after setting it,
check that the summary of the next publication says `held by FORKY_HOLD`. Do not
cancel the publish job: a cancel between push and signature can leave an unsigned
tag.

After the fix is on main, delete the variable.

**Notice.** `forky-freshness` in `nightly-compliance.yml` now fails when, for
a product, no `forky-publish.yml` run has passed the step that moves `:forky`,
forward or back, for 3 days. It goes by the time at which that step ended. A promotion
to the image that `:forky` already has does not count. If a publish job
recorded a hold in that window, the error for the stale tag says
`held by FORKY_HOLD` and when.

## Open question: a boot test before the move

No check boots the image before the move, on forky or on trixie. Measured on
2026-12-28 in installer ISO run 52217085967, on the `ubuntu-latest` runner:

- Enabling KVM and installing QEMU took 8 seconds.
- The step that boots the ISO to a login prompt took 61 seconds, and the test of
  the boot entries 3.5 minutes.

Not measured: installing a product image to a disk on that runner, its disk
space beside the build, and the boot of the installed image. The move does not
wait for a boot test.

## Consequences

- Machines on `:forky` get an image that no check has booted. An image that does
  not boot, or breaks the desktop, can reach them. The way back on a machine is
  `bootc rollback`. Forky stays an opt-in preview with no support claim.
- A failed check before the move leaves `:forky` where it is. The move itself can
  write the tag and then fail when it reads the tag back.
- A move back can wait behind publish jobs of its product. Each has a limit of 2
  hours; on 2026-11-17 they took 24 to 50 minutes.
- Every commit on main counts for the check of the head, also 1 that starts no
  run. When one lands between push and that check, `:forky` does not move. When
  one lands after the check, it does not stop the move.
- Setting the hold needs the right to change the `native-build` environment.
- A hold set during a publish job does not stop the move of that job.

## Alternatives considered

- **Keep the lab proof before each move:** it depends on a person.
- **Separate groups for publish and promote:** the move back does not wait, but a
  publish job that has started can undo it.
- **Compare the commit with that of the current `:forky` image:** can let a commit
  move the tag that only a documentation change followed, but needs more rules.
- **No hold:** the next publish run could undo the move back.
- **Disable the workflow as the hold:** a disabled workflow takes no dispatch,
  so the move back would not work.

## References

- Amends: [ADR-0038](0038-publish-signed-forky-test-images.md),
  [ADR-0039](0039-publish-forky-test-images-of-every-product.md),
  [ADR-0040](0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md),
  [ADR-0041](0041-queue-forky-publish-dispatches-per-product-and-mode.md),
  [ADR-0050](0050-publish-forky-images-automatically.md).
- Builds on: [ADR-0008](0008-digest-first-release-latest-is-promotion.md),
  [ADR-0045](0045-sign-sbom-before-promoting-latest.md) (the order of the
  checks).
- Shapes: [CI/CD](../design/ci-cd.md), [testing](../design/testing.md),
  [bootc secure operations](../bootc-secure-operations.md).
- Enforced by: `test/forky-publish-workflow-test.py`,
  `test/bootc-secure-forky-promotion-test.sh`.
