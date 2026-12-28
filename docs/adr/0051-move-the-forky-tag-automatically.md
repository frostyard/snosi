# 0051 — Move the :forky tag automatically after trixie's checks

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

[ADR-0050](0050-publish-forky-images-automatically.md) publishes forky images
of all 4 products automatically, but machines follow `:forky`, which moved only
by a dispatch after a lab proof of that digest
([ADR-0040](0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md)).
On 2026-12-28 every `:forky` tag still named an image from 2026-11-17, so a
machine on forky had received no update, security fixes included, for 6 weeks.

The maintainer decided on 2026-12-28 that `:forky` moves automatically, with
the checks that move trixie's `latest`, after 1 test in a virtual machine has
passed. This decision takes effect when it is merged; that test comes before
the merge.

## Decision

**The move.** In `forky-publish`, the step `Promote validated digest to forky`
takes the place that `Promote validated digest to latest` has in
`build-images.yml` `secure-build`. It runs only when every step before it
passed: push, signature, strict-policy pull, validation of the pulled image,
label and version checks, signed SBOM, provenance, and the signature check
after the attestation. It moves `:forky` to the digest that these steps
checked, with `promote-forky-image.sh`, which writes no other tag. Each
product moves by itself. A dispatch without `promote` publishes and moves the
same way.

**Only the head of main moves the tag.** The rule of ADR-0050 for the push
applies again to the tag: immediately before the move, the job reads the head
of main. When that is no longer the commit of the run, the image stays
published, `:forky` stays where it is, and the run summary says so. An old run
that is run again therefore never moves `:forky` to old code. When the head
cannot be read, the job fails and the tag stays. All jobs that write `:forky`
of a product, publish and promote, share 1 concurrency group with `queue: max`,
so they never write at the same time.

**No lab proof before each move.** The operator rule of ADR-0040 ends. Trixie
has no such rule for `latest`. The lab still polls `:forky` and tests it after
the move.

**The way back.** The `promote=true` dispatch stays as ADR-0040 describes it.
The next publish run would move `:forky` forward again. The variable
`FORKY_HOLD` of the `native-build` environment stops that. When it is not set,
`:forky` moves. While it has any value, images are still built and published and
only the tag stays. The `promote=true` dispatch works with and without it. To go
back, in this order:

1. Set the hold: give the variable `FORKY_HOLD` of the environment
   `native-build` a value, for example `true`.
2. Promote the earlier image: dispatch `forky-publish.yml` with `promote=true`
   and the good `forky-<timestamp>` tag, once for each affected product.

The order is what makes this safe. A build of the product that has started may
not have seen the hold, but the promotion waits for it and writes after it. A
job that starts later sees the hold, also when its run was created earlier.
That is why the variable belongs to the environment: GitHub documents that
environment-level variables reach the runner after the job starts, and does not
document when a waiting run reads a repository variable. A repository variable
of the same name holds the tag too, but a run that is already waiting may miss
it. The hold has not been tried on GitHub yet: after setting it, check that the
summary of the next publication says `held by FORKY_HOLD`. Do not cancel the build: a cancel between push and signature
leaves an unsigned tag.

After the fix is on main, delete the variable. The next run moves `:forky`.

**Notice.** `forky-freshness` in `nightly-compliance.yml` now fails when
`:forky` of a product has not moved for 3 days, forward or back. It reads the
time of the move from the steps of the workflow runs: the version of the image
is the time of its build, which a move back does not renew. A promotion to the
image that `:forky` already has moves nothing: its move step is skipped and does
not count. When a run in those 3 days was held, the message says `held by
FORKY_HOLD` and when, so a forgotten hold shows too. The run summary of a held
publication says the same.

## Open question: a boot test before the move

No image is booted before the move, on forky or on trixie. A boot test in CI
could stop an image that does not start. What was measured on 2026-12-28, in
installer ISO run 52217085967 on the `ubuntu-latest` runner:

- KVM works there. Enabling it and installing QEMU took 8 seconds.
- 1 ISO boot to a login prompt took 61 seconds. The test of the boot entries,
  with several boots, took 3.5 minutes.

Not measured: installing a product image to a disk on that runner, its disk
space beside the build, and the boot of the installed image. An installed
image also needs a signed boot chain and TPM emulation to say more than "it
starts". Until that is measured, the move does not wait for a boot test.

## Consequences

- Machines on `:forky` normally get a new image after main changes and once a
  day, through the normal update path, at the next reboot. No time is
  guaranteed (ADR-0050).
- A forky image that passes the checks but does not boot, or breaks the
  desktop, reaches those machines. They go back with `bootc rollback`. This is
  why forky stays an opt-in preview with no support claim.
- A failed check leaves `:forky` at the last good image.
- `:latest` and the trixie workflow do not change.
- A publish run and a promote dispatch can now write the same tag, which
  ADR-0041 excluded, so they share a group. The price is that a move back
  waits for a build that has started: up to 50 minutes in the runs of
  2026-11-17, and at most 2 hours for each build that is ahead of it. A machine that already has the bad image
  does not wait: it goes back with `bootc rollback`.
- Every commit on main counts, also 1 that starts no run. When one lands in the
  short time between push and move, `:forky` waits for the next run (ADR-0050).
- Setting the hold needs the right to change the `native-build` environment.
- A hold is read once, when the job starts. Set during a build, it does not stop
  the move at the end of that build; the promotion that follows it does.

## Alternatives considered

- **Keep the lab proof before each move:** it depends on a person, and
  `:forky` stood still for 6 weeks.
- **Separate groups for publish and promote:** the move back does not wait,
  but a build that has started can undo it a few minutes later, or somebody
  must wait for that build or cancel it.
- **Compare the commit with that of the current `:forky` image, and look for
  earlier moves back in the workflow runs:** also lets a commit move the tag that
  only a documentation change followed, but needs a case for each cancelled,
  delayed or repeated run.
- **No hold:** the move back would last less than 1 day.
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
