# Runbook: Secure Image Publication Failure

## Purpose

This runbook is for on-call triage of a failed or stalled `secure-build`
publish in `.github/workflows/build-images.yml`. It covers the digest-first
pipeline described in
[ADR-0008](../docs/adr/0008-digest-first-release-latest-is-promotion.md):
**Push → Sign → Verify → Validate → Promote**, in that pinned order.

Read this when: a `secure-build` job fails at or after "Push immutable version
tag", or `latest` does not reflect an expected new release.

## User impact

Consumers pulling `ghcr.io/frostyard/<profile>:latest` (`snow`, `snowfield`,
`floe`, `sundog`) see one of three things, depending on where the run stopped:

- **Failure before promotion:** this run did not change `latest`. Consumers
  keep whatever `latest` already pointed at. An immutable version tag for this
  run may or may not exist, and no consumer is directed to it.
- **Indeterminate promotion:** the promotion copy may already have moved
  `latest` even though the run reports failure (for example when the
  follow-up inspection failed). Do not assume `latest` is unchanged.
- **Failure after promotion:** the new `latest` can already be visible to
  consumers while later evidence (SBOM, signed SBOM, provenance
  attestation, follow-up verification, manifests, release notes) is missing.

The pipeline only starts promotion after signing, remote verification, policy
validation and the pushed-digest checks all passed. That guarantee holds in
every case above: a later SBOM, provenance, follow-up verification or manifest
failure does **not** imply the image under `latest` is unsigned or unverified.
It does mean evidence is missing and needs follow-up, not remediation by hand.

## Step 1 — Identify where the pipeline stopped

Open the failing `secure-build` run (one matrix job per profile; each profile
publishes and can fail independently) and find the last completed step.

### A. Failures before promotion (`latest` not changed by this run)

1. `Push immutable version tag` — the helper checks for the 14-digit tag before
   every push and retries at most 3 times for transient blob-upload failures.
   It stops with no additional push if the tag already exists, because an
   immutable tag must not move. A failed push step may leave no tag, a tag from
   an earlier attempt, or a tag created by this very step: the helper can
   succeed at `buildah push` and then fail reading the digest or inspecting
   the registry, so an immutable tag can exist even though no candidate digest
   was recorded. Inspect the tag read-only before drawing conclusions. Do not
   assume a rerun can replace it.
2. `Sign immutable image digest` — `cosign sign` failed against the pushed
   digest (never a tag). Check Cosign auth: it receives registry auth only
   through command-scoped `DOCKER_CONFIG`, not `--registry-config`. The
   version tag may exist but is not signed by this run.
3. `Verify pushed secure image` — remote verification
   (`shared/bootc-secure/ci/verify-published-image.sh`) failed: capability
   labels, tag→digest agreement, or `cosign verify` against the committed
   `cosign.pub` did not match.
4. `Validate policy-copied secure artifact` — the policy-gated `skopeo
   copy` succeeded but `test/bootc-secure-artifact-test.sh` rejected the
   copied bytes.
5. `Check core Flatpak label on pushed digest` or `Check image version
   annotation on pushed digest` — the pushed digest failed a pre-promotion gate.

In all of these, this run did not change `latest`. The immutable version tag
may or may not exist, and if it exists it is not a release. Do not manually
push or retag `latest`; per ADR-0008 `latest` is only moved by the promotion
step.

### B. Indeterminate: `Promote validated digest to latest`

`promote-published-image.sh` first runs the registry-to-registry `skopeo copy
--all "$IMAGE@$DIGEST" "$IMAGE:latest"`, then inspects `latest` and fails
unless it resolves to the expected digest. A failure in this step can mean:

- the copy failed and `latest` is unchanged;
- the copy succeeded but the inspection failed (network, auth), so `latest`
  **may already be the new digest**; or
- the inspection resolved to a different digest, for example because another
  run moved `latest` in between.

The step's failure alone does not say which. Treat `latest` as unknown until
Step 3's digest comparison settles it.

### C. After promotion (new `latest` may already be visible)

In workflow order, these run after the promotion step; each can fail while
`latest` already points at the new digest:

- `Upload SBOM` (attach and rediscover the `application/vnd.syft+json`
  referrer) and `Sign SBOM`
- `Attest build provenance`
- `Re-verify key signature after attestation` (a post-hoc alarm, not a gate)
- `Move manifests` and `Upload manifests to R2`
- snow tag recording and artifact upload, and the separate `release` job
  (see Step 4 and 4b)

These do not undo promotion and do not imply an unsigned image. They leave
evidence missing. Report a missing SBOM referrer or SBOM signature as missing
evidence; a missing SBOM referrer also means the image cannot be found as a
release predecessor (Step 4).

## Step 2 — Confirm the guard did not silently permit reordering

Run the static, network-free guard locally against the checked-out workflow:

```sh
./check-bootc-publication-guard.sh
```

It asserts the five named steps (Push, Sign, Verify, Validate, Promote)
appear exactly once each, in monotonically increasing line order, in
`.github/workflows/build-images.yml`. If this fails, the workflow itself
was edited out of contract — fix the step order before re-running the
pipeline, don't just re-trigger it.

## Step 3 — Read-only triage, then decide on a retry

Triage uses only read-only inspection (run logs, `skopeo inspect`, `oras
discover`, `cosign verify`); make no registry changes while doing it.

1. **Record the candidate.** Take the profile, version tag and candidate
   digest from the run (the push step output; later steps show it in their
   expanded commands). If the push did not finish, there may be no candidate.
2. **Observe, then attribute separately.** For the affected profile, read the
   current registry digest of `latest` and compare it with the candidate and,
   if known, the previous `latest` digest (from the previous successful run or
   consumer reports). This establishes what `latest` serves now, not which run
   moved it:
   - equals the candidate: `latest` currently serves the candidate. Whether
     this run's copy or something else put it there is settled by the
     promotion step's log, not by the lookup alone;
   - equals the previous digest: `latest` is currently unchanged from before.
     That is consistent with promotion not happening, but cannot rule out that
     a copy happened and was reverted by a later run;
   - equals neither, or the previous digest is unknown: the lookup cannot
     say whether this run failed before promotion (and `latest` is simply the
     unchanged previous digest) or another run moved it. Do not conclude
     either way yet.
3. **Resolve attribution.** Read the promotion step's logs for this run (did
   the copy report success?) and check whether a later run for the same
   profile has completed or is in progress; it may have promoted a newer
   digest. An older failed run is not a reason to touch `latest`. If logs and
   later runs do not resolve it, treat attribution as uncertain.
4. **Identify missing evidence** for the candidate digest, if there is one:
   the immutable version tag, the cosign signature, the SBOM referrer and its signature,
   the provenance attestation, and manifests/release notes. Stale or partial
   evidence is a finding to report, not a state to fix by hand.
5. **Escalate uncertainty.** If the digests and logs do not settle where
   `latest` points or which run moved it, if promotion is indeterminate, or if the evidence is inconsistent
   (for example `latest` is the candidate but signature verification fails),
   stop and escalate (Step 5) before any retry.

Then decide:

- **Failure before promotion, transient cause** (registry timeout, runner OOM,
  disk space): a new workflow run is acceptable once triage shows `latest` is
  as expected. Do not assume a rerun resumes at the failed step: it can
  re-execute earlier steps, and it cannot overwrite an immutable tag. If the
  helper reports the tag exists, that is the guard working, not an infrastructure
  fault to bypass.
- **Signing, verification or policy failure:** do not retry blindly. These
  steps fail closed by design (see
  [bootc-secure-operations.md](../docs/bootc-secure-operations.md#build-modes-and-publication)).
  A verify or validate failure suggests credentials, `cosign.pub` or the
  containers policy diverged from what the image contains; fix the divergence
  first.
- **Indeterminate promotion or failure after promotion:** do not retry until
  triage has established which digest `latest` serves and which evidence is
  missing. The missing evidence may need a fix from the workflow owners rather
  than a rerun; a rerun builds a new candidate and does not repair the earlier
  digest.
- **`latest` did not move and a version tag exists:** that is the designed
  half-state, not an incident by itself. Consumers pinned to the version tag
  are unaffected. Wait for the next normal run once the cause is fixed.

Never retag, push to `latest` directly, or bypass a gate to speed up
recovery.

## Step 4 — Predecessor / release-notes gap (no incident, but visible)

If a release ships with empty/missing changelog notes, check whether
`shared/bootc-secure/ci/resolve-snow-release-predecessor.sh` skipped
(`skip=true`) because no prior release had a release marker, a resolvable
digest and a discoverable `application/vnd.syft+json` SBOM referrer (the
resolver does not verify the SBOM signature; report a missing signature as
missing evidence). This is the fix for the
run-30627996880 incident (a failed-build, no-SBOM tag was previously picked
as predecessor by guessing from registry tag listings). An empty changelog
is the correct, safe outcome here — do not "fix" it by reintroducing tag
listing as a fallback; that reintroduces the original incident class.

## Step 4b — Release job 403 `Resource not accessible by integration`

The `release` job failed at `Create GitHub Release` with
`HTTP 403: Resource not accessible by integration`. Cause: the
`.github/workflows` tree of the tag commit differed from the tree on the
default branch, and `GITHUB_TOKEN` cannot create a tag in that case (it cannot
get the `workflows` permission). The helper compares the 2 tree identities, so
a workflow renamed out of the directory also counts; a compare file list would
miss it and stops at 300 files.

- The fix is the `WORKFLOW_PAT` repository secret with the `workflow` scope.
  Without it, `shared/bootc-secure/ci/create-github-release.sh` fails the job
  with an `::error::` that names the 2 `.github/workflows` tree identities.
- A re-run of an old run uses the old workflow definition at the old commit,
  and main still differs, so a re-run fails the same way. The release job runs
  only on a push to main; the next release's changelog starts at the last
  released Snow tag, so it covers the gap.
- The published images, their immutable timestamp tags, signatures and
  `latest` are unaffected; only the GitHub release object is missing. Brian
  can create it by hand with his own account: `gh release create <date>.<N>
  --target <built commit SHA> --title "Build ..."` with notes that end in the
  `<!-- snow-tag: <snow timestamp tag> -->` marker.

## Step 5 — Escalate / close out

- If root cause is unclear after Steps 1–4, promotion is indeterminate,
  or evidence is missing and you cannot say which digest `latest` serves, or the guard (Step 2) is
  green but the failure recurs across profiles (`floe`, `snow`,
  `snowfield`), open an incident using
  [.github/ISSUE_TEMPLATE/incident_report.md](../.github/ISSUE_TEMPLATE/incident_report.md).
- Once resolved, write up a postmortem using
  [docs/postmortem-template.md](../docs/postmortem-template.md),
  referencing the ADR-0008 run-30627996880 postmortem as a format example.

## References

- [ADR-0008 — Publish by digest; `latest` is a promotion, never a push](../docs/adr/0008-digest-first-release-latest-is-promotion.md)
- [docs/bootc-secure-operations.md](../docs/bootc-secure-operations.md)
- `check-bootc-publication-guard.sh`
- `.github/workflows/build-images.yml` (`secure-build` job)
- `shared/bootc-secure/ci/verify-published-image.sh`
- `shared/bootc-secure/ci/promote-published-image.sh`
- `shared/bootc-secure/ci/resolve-snow-release-predecessor.sh`
