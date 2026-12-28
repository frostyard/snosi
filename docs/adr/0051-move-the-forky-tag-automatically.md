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

**Never to older code.** GitHub does not promise the order of runs, and an old
run can be run again. So the step before the move,
`check-forky-source-order.sh`, reads the commit of the current `:forky` image
from its `org.opencontainers.image.url` label and asks GitHub how the 2 commits
are ordered. `:forky` moves when its commit is the same or an ancestor. When
`:forky` is newer, the image stays published and the tag stays. When the step
cannot tell, the job fails and the tag stays. All jobs that write `:forky` of a
product, publish and promote, share 1 concurrency group with `queue: max`, so
nothing moves the tag between this check and the move, and nothing that waits
is replaced.

**No lab proof before each move.** The operator rule of ADR-0040 ends. Trixie
has no such rule for `latest`. The lab still polls `:forky` and tests it after
the move.

**The way back.** The `promote=true` dispatch stays as ADR-0040 describes it.
The next publish run would move `:forky` forward again. The repository variable
`FORKY_HOLD` stops that. When it is not set, `:forky` moves. While it has any
value, images are still built and published and only the tag stays. The
`promote=true` dispatch works with and without it. To go back, in this order:

1. Set the hold: give the repository variable `FORKY_HOLD` a value, for
   example `true`.
2. Promote the earlier image: dispatch `forky-publish.yml` with `promote=true`
   and the good `forky-<timestamp>` tag, once for each affected product.

The promotion waits for a build of its product that has started, and then has
the last word. Do not cancel that build: a cancel between push and signature
leaves an unsigned tag. GitHub does not document when a waiting run reads the
variable, so a run that was created before a move back never moves `:forky`
after it, whatever it read (`moved-back` in `check-forky-source-order.sh`).

After the fix is on main, delete the variable. The next run moves `:forky`.

**Notice.** `forky-freshness` in `nightly-compliance.yml` now fails when
`:forky` of a product has not moved for 3 days, forward or back. It reads the
time of the move from the steps of the workflow runs: the version of the image
is the time of its build, which a move back does not renew. When the hold is
set, the message says `held by FORKY_HOLD`, so a forgotten hold shows too. The
run summary of a held publication says the same.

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
- Running an old publish run again does not move `:forky` to old code.
- The publish job may read workflow runs (`actions: read`), nothing more.

## Alternatives considered

- **Keep the lab proof before each move:** it depends on a person, and
  `:forky` stood still for 6 weeks.
- **Separate groups for publish and promote:** the move back does not wait,
  but a build that has started can undo it a few minutes later, or somebody
  must wait for that build or cancel it.
- **Compare the versions of the images, not the commits:** the version is the
  time of the build, and a delayed older commit is built later.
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
