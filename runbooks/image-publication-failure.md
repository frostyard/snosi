# Runbook: Secure Image Publication Failure

## Purpose

On-call triage for a failed, cancelled or stalled `secure-build` or `release`
job in `.github/workflows/build-images.yml`. The pipeline is digest-first
([ADR-0008](../docs/adr/0008-digest-first-release-latest-is-promotion.md), amended by
[ADR-0045](../docs/adr/0045-sign-sbom-before-promoting-latest.md)):
**Push → Sign → Verify → Validate → Attach and sign SBOM → Attest → Re-verify →
Promote**, then upload manifests and the Snow tag artifact.

Two rules apply throughout:

- **A failed or cancelled step may still have written.** A step that never
  started made no write. A step that started and then failed, timed out or was
  cancelled may have pushed, signed, promoted, attached or uploaded before it
  stopped. Check the target; never infer that a write is absent.
- **An observation is not an attribution.** A registry lookup shows what a tag
  serves now. It does not show which run put it there.

Triage is read-only. Never push, retag, sign, attest, or create a tag or
release by hand, and never bypass a gate to speed up recovery.

## User impact

For each profile (`floe`, `snow`, `snowfield`, `sundog`):

- **Promotion never started:** this run did not move `latest`. Its version tag
  may exist, but that tag is not a release.
- **Promotion started but did not succeed:** `latest` may or may not have moved.
- **Promotion succeeded:** the post-copy inspection observed the signed and
  validated candidate at `latest` then. Later evidence may be incomplete.

## Step 1 — Find where the run stopped

Each matrix leg publishes one profile and fails independently: check all 4.
Find the last step that **started**, not the last that passed. If the log is
cut off (runner lost), treat every step it could have reached as unknown. A
new main push waits for the active run; GitHub replaces any pending run in the
same group. A manually cancelled run or a run cancelled under the old workflow
still needs the same checks as a failed one.

### A. Before promotion

`Download Syft` runs before `Generate SBOM` and before any image push, on
both trixie and forky. The job tries the same pinned version up to 3 times,
waiting 10 seconds before each retry. If the last attempt fails, this leg
stops without pushing an image; check the download logs rather than bypassing
the SBOM step.

1. `Push immutable version tag`: the helper makes at most 3 push attempts in
   total. Before each one it checks for the tag, and it stops if the tag exists
   or the check fails for any reason other than `manifest unknown`. The tag can
   exist after a failure: an attempt may have landed before it reported an
   error, or the push succeeded and the digest check after it failed. "Tag
   exists before push" is the guard working; do not work around it.
2. `Log in to ghcr.io`, `Install Cosign`: the tag was pushed, but the logs may
   not show its digest.
3. `Sign immutable image digest`: a signature may exist despite the failure.
4. `Verify pushed secure image` (labels, tag-to-digest agreement, `cosign
   verify`, policy-gated copy), `Validate policy-copied secure artifact`, and
   the 2 `... on pushed digest` checks: a gate failed closed.
5. `Install ORAS`, `Login to GHCR with ORAS`, `Upload SBOM`, `Sign SBOM`,
   `Attest build provenance`, and `Re-verify key signature after attestation`:
   a failure leaves the candidate at its immutable tag; this run does not move
   `latest`. Check which attachments already landed.
   A failed key re-verification can mean downstream verifiers
   such as Firn's preflight would reject the candidate. Keep the log and
   escalate (Step 5).

### B. `Promote validated digest to latest`

The helper copies the digest to `latest`, then inspects `latest`. If the log
shows a post-copy inspection error or a digest mismatch, the copy
had already returned success. If the copy itself failed or was cancelled, the
write may still have landed. Treat `latest` as unknown until Step 3.

### C. After promotion

The job uploads manifests to R2, then records and uploads the snow tag
artifact. A failure undoes nothing already published. Check each item, then
report what is missing.

## Step 2 — Check the publication guard

In a checkout of the failed run's commit:

```sh
./check-bootc-publication-guard.sh
```

**Read the output even when it exits 0; treat any `FAIL:` line as a failure.**
The guard checks the order of 6 steps: Push, Log in to ghcr.io, Sign, Verify,
Validate, Promote. Check for a missing or duplicate step in the workflow
itself, and check the metadata sequence separately. The exit status alone
does not establish either. Investigate any discrepancy before a new run.

## Step 3 — Triage each affected profile

1. **Record the candidate.** Take the version tag and digest from this run's
   logs; `Sign immutable image digest` is the first step whose log shows the
   digest, as `DIGEST` under `env:` (its command shows only `$DIGEST`). If the
   logs do not show a digest, the candidate is **unknown**.
   Do not substitute the digest that a version tag serves now, or an image
   chosen by its timestamp. Such a lookup is only an observation.
2. **Observe `latest`** with `skopeo inspect`. Compare it with the candidate
   and with the previous digest, if a promotion log of an earlier run shows it.
   A match with the previous digest does not rule out intervening writes.
   A mismatch does not establish which run, if any, moved the tag.
3. **Attribute** only from logs: this run's promotion step, and any other run
   (including reruns) that reached promotion for this profile. If they do not
   settle it, record the attribution as uncertain.
4. **List the evidence** for a known candidate: version tag, image signature,
   SBOM referrer (`oras discover`) and its signature, provenance, manifests.
   Record a failed lookup as unknown, not as missing. For `cosign verify`, use
   the `cosign-release` that the workflow pins, with
   `--new-bundle-format=false`. On attested digests 3.1.7 needs that flag, and
   2.6.3 to 2.6.6 fail even with it.

### Decide

- **`latest` or its attribution is uncertain, evidence is inconsistent, or a
  signature check failed:** stop and escalate (Step 5). No new run yet.
- **Another gate failed:** find the cause and fix it through review; do not
  retry blindly.
- **Transient cause before promotion, and `latest` is as expected:** a leftover
  version tag is the designed half-state, not an incident. Leave it. Wait for
  the next normal run, or ask a maintainer to authorize a fresh one.
- **Evidence is missing after promotion:** report it. A new run publishes a new
  digest; it does not repair this one.

### Fresh run, not a rerun

**Do not rerun an old workflow run.** A rerun does not resume: a rerun
`secure-build` job starts again from the first step, on the run's original
commit, under a new version tag. If it passes, it moves `latest` to that old
source, even when a newer run has already published.

After triage, prefer a fresh run of current `main`, authorized by a maintainer:

- `workflow_dispatch` on `main` publishes and promotes all 4 profiles. It creates
  **no GitHub release**: the `release` job runs only for `push` events.
- A push to `main` that the workflow's `paths-ignore` does not exclude
  publishes and also runs the `release` job.

## Step 4 — The GitHub release is missing

First check read-only whether the release and its tag exist: the helper can
fail after it created them. Resolve the GitHub tag to a commit and compare it
with the built SHA. A pre-existing tag can point elsewhere. Escalate a mismatch
or an unresolved target; never move the tag by hand. The `release` job does not
write to the registry. Check each profile's own `secure-build` leg.

### No release, and no failed release step

- **Job skipped:** the run was not a push to `main`, or it was cancelled.
- **Warning `snow leg did not push this run`:** the `snow-tag` artifact was not
  available. Do not take the text literally: the snow leg uploads it after
  promotion and manifest upload, so snow may already be promoted. Triage that leg.
- **`skip=true` from `Resolve previous and current snow tags`:** the job stays
  green, and no changelog, tag or release is created. It is **not** a release
  with blank notes. The resolver found no earlier release with a `snow-tag`
  marker, a resolvable digest and an `application/vnd.syft+json` referrer.
  Read its warnings: a registry or auth error also disqualifies a candidate.
  Skipping is the safe result. Report the cause, and never add registry tag
  listing as a fallback; that caused the run-30627996880 incident (ADR-0008).

### `HTTP 403: Resource not accessible by integration`

`shared/bootc-secure/ci/create-github-release.sh` compares the
`.github/workflows` tree of the built commit with the default branch. Escalate
to a maintainer with the message it printed:

- **Could not read the tree:** the 403 is unclassified; do not assume a cause.
- **Trees are the same:** not the workflow-file case. The maintainer checks the
  token, the Actions workflow permissions and the tag rulesets.
- **Trees differ, no `WORKFLOW_PAT`:** escalate the missing fallback to the owner.
- **Failed with `WORKFLOW_PAT`:** the helper already retried; include the error.

Only the workflow tags and releases (`AGENTS.md`). The resolver takes the first
qualifying older Snow marker in GitHub response order, not necessarily the
newest Snow tag. Check the actual changelog range; do not assume gap coverage.

## Step 5 — Escalate and close out

Open an [incident report](../.github/ISSUE_TEMPLATE/incident_report.md) when
Step 3 says to escalate, the re-verify alarm fired, the cause is unclear, or a
failure recurs across profiles. Give the run URL, last started step, candidate
(or "unknown"), observed digests, and what is uncertain. For a suspected security
issue, open no public report: use the [security policy](../SECURITY.md) and
[incident response](../docs/bootc-secure-operations.md#incident-response).
Once resolved, write a [postmortem](../docs/postmortem-template.md).
