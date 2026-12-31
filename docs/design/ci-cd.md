# CI/CD pipeline

Decisions: [ADR-0008](../adr/0008-digest-first-release-latest-is-promotion.md)
(digest-first OCI publication),
[ADR-0011](../adr/0011-mkosi-bootstrapped-and-pin-shared.md) (mkosi pin),
[ADR-0018](../adr/0018-remove-native-ab-and-nbc-lanes.md) (bootc-only
output; retained ISO publication). The deleted native build/retention
workflows are documented only in
[native publication history](../native-ab-publication.md).

## Build and publish workflows

| Workflow | Inputs and output | Publication boundary |
| --- | --- | --- |
| `.github/workflows/build.yml` | Builds base and sysexts in two mkosi invocations (himmelblau has its own scoped sandbox tree and `continue-on-error`), then moves artifacts and manifests into publish layout | R2 upload by repogen v0.7.5 (payloads before metadata, retried; `SHA256SUMS` and its signature written only on an unchanged ETag) outside pull requests; `skip-published-identities` skips every identity the signature-verified `SHA256SUMS` already lists and uploads nothing when nothing is new; main push runs are never cancelled by a newer push. Runs on a push or pull request only for the files that a sysext build reads (`test/sysext-build-inputs-test.py` derives them), and daily at 03:15 UTC. mkosi compresses at zstd level 3; before the upload `scripts/recompress-new-sysexts.sh` gives level 19 to the sysexts that are not published yet ([ADR-0066](../adr/0066-build-only-what-a-change-needs-in-ci.md)). PR build has only `contents: read`. A second job, `build-forky` (`needs: build`; not on pull requests, where `test-forky` runs the same steps beside `build` and uploads nothing), builds the forky sysexts with `mkosi --release forky build` (no himmelblau), checks their names with `shared/suite/forky/check-sysext-names.sh`, then publishes them with the same repogen pin to the same `ext/<name>/` directories and its manifests to `manifests/forky/` ([ADR-0037](../adr/0037-build-forky-as-a-second-suite.md); `test/build-workflow-permissions-test.py`). This is the canonical mkosi action pin for the Justfile and retained ISO helpers. |
| `.github/workflows/build-images.yml` | Four bootc OCI profiles (`snow`, `snowfield`, `floe`, `sundog`) | PR mechanics builds use no secrets and do not publish. Protected main-branch builds sign and verify each immutable digest before copying it to `latest`. |
| `.github/workflows/forky-mechanics.yml` | Forky build of Floe, Snow, Snowfield and Sundog (`mkosi --release forky`, [ADR-0037](../adr/0037-build-forky-as-a-second-suite.md)) on pull requests that change an image input (the `paths-ignore` list of `build-images.yml`), nightly at 05:45 UTC and on dispatch; nightly and on dispatch the sysexts too (on pull requests `test-forky` of `build.yml` builds them) | Publishes nothing: `contents: read`, no secret, no registry login. The build step is `continue-on-error`; `shared/suite/forky/classify-build.sh` passes a failed build only when every apt error matches a row of `shared/suite/forky/known-gaps.tsv`, and fails a passing build while a row remains. After a passing sysext build, `shared/suite/forky/check-sysext-names.sh` requires exactly 1 versioned `<id>_<version>_14_<arch>.raw*` file for each `Format=sysext` image of `mkosi --release forky --json summary`, and no other versioned file (`test/forky-sysext-names-test.sh`). |
| `.github/workflows/forky-publish.yml` | Pushes to main that start `build-images.yml` (and changes of its own file) and a daily schedule, but not a repository dispatch, which needs only `contents: write`: the forky secure images of Floe, Snow, Snowfield and Sundog ([ADR-0050](../adr/0050-publish-forky-images-automatically.md)). Manual dispatch: the 1 product that the required `profile` choice input selects (`mkosi --release forky`, `SNOSI_BOOTC_SECURE_SUITE=forky`, [ADR-0038](../adr/0038-publish-signed-forky-test-images.md), [ADR-0039](../adr/0039-publish-forky-test-images-of-every-product.md)) | A `select` job (no token, checkout or secret, main gate) maps a dispatch through `env:` to exactly 1 matrix entry, and an automatic run to all 4, from a fixed table equal to the `secure-build` matrix, and fails on any other profile. The products fail independently (`fail-fast: false`), and no trixie job depends on them; an automatic run builds at most 2 at a time (`max-parallel: 2`). Before the immutable push, each product reads the source commit of the current GHCR `:forky` digest. The candidate must descend from it, or have the same commit and a newer image version; a rerun also needs its commit to be the head of main. Unreadable state fails before the push ([ADR-0076](../adr/0076-advance-forky-without-waiting-for-main.md)). The publish job runs only from main in `native-build`, with the steps, credentials, Cosign key, SBOM and provenance of `build-images.yml` `secure-build`. Pushes the immutable `ghcr.io/frostyard/<product>:forky-<version>` tag and, in the place of the `latest` promotion, moves `:forky` to it, unless the `native-build` environment variable `FORKY_HOLD` has a value ([ADR-0051](../adr/0051-move-the-forky-tag-automatically.md)); never `latest` or a trixie tag, no R2 manifests, no release. Test images with no support claim; `test/forky-publish-workflow-test.py` holds the step list to `secure-build`. With `promote=true` and a `source_tag` ([ADR-0040](../adr/0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md)) the publish job is skipped and `forky-promote` (`contents: read`, `packages: write`, `native-build`, main gate) resolves the tag to its digest, writes the plan (product, source tag, target and previous `:forky` digest) to the step summary, verifies the Cosign signature and the version label and annotation of that digest, and only then moves `:forky` with `promote-forky-image.sh`, its only registry write. A `source_tag` without `promote` fails in `select`. That dispatch is the way back to a known-good `forky-<version>` tag: set `FORKY_HOLD`, then promote. The concurrency group of each writing job is per product, the same for publish and promote (`${{ github.workflow }}-<product>-publish`, [ADR-0041](../adr/0041-queue-forky-publish-dispatches-per-product-and-mode.md), ADR-0051). Writing jobs keep `queue: max`. Fresh automatic runs share a workflow group with one replaceable pending slot; dispatches and reruns do not share that slot. No group cancels an active run. |
| `.github/workflows/build-installer-iso.yml` | Firn ISO from the bootc-only catalog | Positive main-push paths, manual or `build` repository dispatch; no PR trigger. Candidate upload, independent public-origin byte and ISO boot checks (the default entry's serial smoke test, then the console and ordinary graphical GRUB entries and the no-display fallback, [ADR-0022](../adr/0022-installer-graphical-and-console-boot-entries.md)), protected index promotion and stable-redirect verification. |
| `.github/workflows/deploy-native-installer-redirect.yml` | Cloudflare Worker for the stable ISO URL, health probe, and live installer info | Validates worker/bucket identity and deploys separately from ISO publication. The Worker resolves the signed-index target through its read-only R2 binding; it does not sign the index. |

Every workflow pins its remote actions the way core ADR-0021 asks, and
`test/workflow-pins-test.py` enforces it for every file in
`.github/workflows/`: a 40-character commit SHA with a trailing `# vX.Y.Z`
or `# vX.Y` release comment, 1 SHA for each OWNER/REPO across all workflows
(core ADR-0090), one top-level `permissions:` of `{}` or read-only grants, and
`persist-credentials: false` on each `actions/checkout` step. No test or guard
holds a literal action SHA (core ADR-0088): `check-bootc-publication-guard.sh`
reads the registry login and release checkout pins from their steps and checks
the action, the 40-hex SHA and the version comment, so a Dependabot bump that
keeps them passes, and the owner reviews the upstream diff in the bump pull
request. The test holds
the 2 allow lists: `BRANCH_PIN_ALLOW` for the untagged repositories whose
pins name a dated default-branch commit, and `READ_ALL_ALLOW` for
`scorecard.yml`, whose job replaces the top-level `read-all` grant.

Pull request jobs and `forky-mechanics.yml` do not free disk space first; the
publishing jobs do (ADR-0066). The step "Show disk space (end)" of each job
shows what is left before the cleanup of the build output.

`build-images.yml` cancels superseded pull-request mechanics runs only.
Main pushes and dispatches on `main` share one workflow-level group: a new run
waits for the active run, including its release job if eligible. GitHub keeps
only the newest pending run in the group. The release job still requires a
non-cancelled main push and needs the Snow tag artifact to create a release.

The group serializes publication, not source commits. An active main push
cannot promote after a newer push that waited behind it. A fresh dispatch
uses the main tip at trigger time (`repository_dispatch` uses the default
branch); it publishes but does not create a GitHub release. A rerun of an old
publish can still move `latest` to a fresh build of the original commit after
a newer commit has published. For recovery, follow the
[publication runbook](../../runbooks/image-publication-failure.md#fresh-run-not-a-rerun).

`build-images.yml` resets mkosi dependencies to `base` in each matrix job.
Neither OCI workflow passes `--sandbox-tree=shared/himmelblau/sandbox`, so
himmelblau's third-party APT source never reaches an image build
([ADR-0020](../adr/0020-scope-third-party-apt-sources.md)).
The `mechanics-build` job also runs `test/frostyard-apt-image-component-test.sh
--live` on each built image: it checks that the image ships no Frostyard APT
source and that `apt-get update` against the live repository, with only the
sandbox `frostyard.sources` (`main image`, core ADR-0059), prints no warning.
Both OCI build jobs write
`/etc/containers/containers.conf.d/99-snosi-ci-runtime.conf` to select the
runner's bundled `runc`: hosted Podman 5.8.4 (runner image 20260726) with its
default crun rejects the generated OCI version for the nested `podman run`
calls of secure UKI assembly and chunking. The step fails when Podman reports
another runtime, and it changes only the disposable runner, not an image
(`test/bootc-secure-ci-test.sh` guards it).
Protected assembly obtains signing credentials through transient mode-0600
runner files. The supplied MOK certificate and derived PCR public key must
match `shared/native-ab/keys/mok-2026.crt` and
`shared/native-ab/keys/pcr-signing-2026.pub`. Private bytes never enter OCI
layers and runner-local keys are removed before registry writes. The
candidate's pinned bootc calculates the storage composefs digest; the
assembled image is checked again to ensure digest continuity. Local and
policy-copied artifact validation run the candidate image's own bootc through
host Podman; a host `bootc` must never become a prerequisite, because it would
be an unpinned version at the digest-authority boundary
(`test/bootc-secure-static-test.sh` rejects it). A step `env:` entry does not
cross `sudo`, so the packaging step assigns each `SNOSI_BOOTC_*` variable and
credential path again after `sudo`; `sudo --preserve-env` is not used, so the
privilege boundary stays visible at the call site. A new `SNOSI_BOOTC_*`
variable needs the `env:` line, the `sudo` assignment and an entry in the
fixed variable lists of `check-bootc-publication-guard.sh`; the guard checks
only the variables it lists, and fails a listed variable that is not
forwarded. Registry
authentication uses the run-scoped `GITHUB_TOKEN`; PR jobs have no registry
write permission. `shared/bootc-secure/ci/push-immutable-image.sh` pushes the
immutable version tag: at most 3 attempts for a transient GHCR blob-upload
fault (#1216, #1217); it checks for the tag before every push and stops if
the tag exists, so the tag never moves, and requires the registry digest of
the tag to equal buildah's digest file. Cosign 3 signs and verifies with
`--new-bundle-format=false` (signing also with `--use-signing-config=false`):
the key signature stays a `sha256-<digest>.sig` attachment, which the bootc
policy, older installer ISOs and Firn read. Without the flag, Cosign 3
`verify --key` refuses a digest that has a certificate-signed provenance
referrer, and `sign` writes
a format the bootc policy cannot see. Cosign signs and verifies the immutable
digest. `latest` moves only after remote signature, label, policy-copy and
artifact checks, SBOM upload and signing, build provenance attestation, and
post-attestation key signature re-verification all succeed
([ADR-0045](../adr/0045-sign-sbom-before-promoting-latest.md)). Every published image carries
`org.opencontainers.image.version` as both a config label and a manifest
annotation, equal to os-release `IMAGE_VERSION`; bootc reads the annotation.
`shared/outformat/image/check-image-version.sh` checks the local image and
the pushed digest before promotion. Syft SBOMs attach via ORAS. Snow release
discovery requires a previous signed immutable Snow image with the exact Syft
SBOM referrer, not an arbitrary tag. The Snow leg records and uploads the
`snow-tag` artifact only after the SBOM upload, SBOM signature, provenance
attestation and manifest upload succeed, so a failed metadata step skips the
release instead of releasing an incomplete image
(`check-bootc-publication-guard.sh` pins the step order). The release job
creates the release tag
with `GITHUB_TOKEN`. When GitHub refuses that tag with
`HTTP 403: Resource not accessible by integration` because the
`.github/workflows` tree of the built commit differs from the tree on the
default branch, `shared/bootc-secure/ci/create-github-release.sh` compares the
two tree identities and retries once with the `WORKFLOW_PAT` secret; it then
checks that the tag points at the built commit. Any other failure fails the
job. Every packaging lane stamps the
product's `org.frostyard.core-flatpaks` label and checks it on the packaged
image before any push ([core Flatpak sets](../integration-contracts.md#core-flatpak-sets)).

### Snow What’s new

[ADR-0057](../adr/0057-ship-whats-new-with-snow.md) defines the
[fragment workflow](../../changelog.d/README.md). After mkosi produces the
Snow or Snowfield directory, the build host uses the checkout’s complete Git
history to install `/usr/share/frostyard/<IMAGE_ID>.whats-new.json` (0644)
before packaging, so the signed image contains the notes. This works the
same way for Trixie and Forky and does not put Git or Node in the image.
A raw `mkosi build` is just the directory build; use `just snow` or
`just snowfield` to include the notes in a local Trixie build.

The JSON object has `schema_version: 1`, `image_id`, `suite`, `key_packages`
(package name globs) and `notes`. Each note has a stable string `id`, UTC
`merged_at` timestamp, `suite` (`both`, `trixie` or `forky`), `category` and
plain `text`. Notes are newest first and at most 90 days old at build time.
The file in a Snow image includes only its suite and `both`. In the public
`snow.whats-new.json` attachment, the top-level suite is `all` and the notes
retain their individual suite labels. The attachment is a rolling window,
not a claim that a matching Forky build was published on every Trixie release.

The release body shows those sentences whose fragments were added after the
previous eligible Snow release commit, including any backfill added in that
interval. Its package sections still compare the same two Trixie SBOMs. The
Snow image tag marker and the permissions, gates and separate Forky
publication are unchanged. The [local reader contract](../integration-contracts.md#snow-whats-new-files)
covers the running and waiting files and package history. No ChairLift page
is built here.

### Installer publication

`build-installer-iso.yml` retains the scripts at `shared/native-ab/publish/`
and the mkosi pin helpers at `shared/native-ab/ci/`. `native` in their names
and in `isos/native/v1/` does not mean an A/B product. The ISO's published
index is signed with the protected OpenPGP private key and verified against
the public `shared/native-ab/keys/import-pubring.gpg` trust root. The
signature is promoted before the manifest, then both are checked over the
served origin. `test/iso-publication-pipeline-test.sh` covers candidate,
HTTP Range, tampering and index promotion with a throwaway signing key and
local origin. The stable URL Worker derives its version from the R2 index
and never guesses a fallback. The same Worker derives
[`installer-info.json`](../native-ab-publication.md#live-installer-info)
from a separate facts file only when it names the live ISO. Uploading the
facts is best-effort and separate from the server-side ISO copy. An absent,
invalid, or stale facts file gives 503 without gating promotion. After the
new index and the redirect verify,
the promote job runs `shared/native-ab/publish/retention.sh --execute`
([ADR-0036](../adr/0036-prune-installer-isos-after-promotion.md)). It keeps
the live `snosi-installer_<version>_x86-64.iso`, the two versions before it
and every object younger than 24 hours, and deletes older installer ISOs,
stale `.candidate/` scratch and the `.history/` index pair of each ISO it
deletes. The step is the last in the job, and a failed delete fails the job. It verifies the live
signed index first and deletes nothing when that fails. One run deletes at
most 30 objects: a larger plan deletes nothing, prints its list and warns,
and a maintainer clears it by dispatching the workflow with
`retention_max_delete`. Every other R2 object stays under ADR-0018's
exact-object gate.

### Recovering a published installer ISO

An ISO lives at its signed index and its version URL; changing the Firn APT
pins in `shared/firn-installer/mkosi.conf` moves neither. `promote-iso`
replaces the live index only with a candidate that passed
`shared/native-ab/publish/verify-remote.sh`, the serial smoke boot and all 4
boot-entry legs, so a bad ISO stays live until a replacement ISO builds,
passes and promotes. To recover, revert the complete paired Firn pin change in
a reviewed pull request: the pins in `shared/firn-installer/mkosi.conf`, the
matching checks in `test/firn-installer-iso-test.sh` and the testing contract
in `docs/design/testing.md`, because a pins-only revert fails the static gate.
The merge starts `build-installer-iso.yml`, which builds a new ISO under a
fresh `version=$(date -u +%Y%m%d%H%M%S)`, uploads it as a candidate, and
replaces the live index only after those checks pass. It then verifies the
served index with `verify-published-index.sh` and the stable URL with
`verify-installer-redirect.sh`. The bad ISO stays in the bucket and usable by
its version URL until `retention.sh` prunes it (ADR-0036 keeps the live ISO
and the two before it), and `shared/native-ab/publish/` has no withdraw step.
The same merge also starts `build-images.yml`, which rebuilds and publishes
the 4 bootc OCI products; those products do not take the Firn installer pins,
so the image rebuild is trigger cost, not a second change.

The public-origin HTTP checks retry transient transport failures. Three of
the last 60 runs of this workflow failed with `curl: (56) Recv failure:
Connection reset by peer` in the middle of a full GET of the ISO candidate,
a transient edge fault rather than a verdict about the object. Plain curl
`--retry` does not retry errors 56 (recv failure) or 18 (partial body), so
`http_size`, `http_get_sha256` and `http_get_to_file` in
`shared/native-ab/publish/publish-lib.sh` pass `--retry-all-errors` with
`PUBLISH_HTTP_GET_RETRIES` (default 5) and
`PUBLISH_HTTP_GET_RETRY_MAX_TIME` (default 300 s). Every call keeps a
`--connect-timeout` and a `--max-time`. No `--retry-delay` is set, so curl
backs off exponentially (1, 2, 4, 8, 16 s: 31 s of delay for a full budget).
Full GETs also use stall detection: a sustained transfer below
`PUBLISH_HTTP_GET_SPEED_LIMIT` (default 1048576 bytes/s) for
`PUBLISH_HTTP_GET_SPEED_TIME` (default 60 s) aborts early, so curl can retry
while the retry window is still open. Before this fix, a slow attempt could run
to `--max-time 600` and never start a retry.
`--retry-max-time` caps the whole window. The boot smoke test's ISO download
uses the same retry options (without the stall floor), and `verify-installer-redirect.sh` uses them on its
three curls. The checks still fail closed: after the last attempt the
helper returns non-zero and the caller exits with its existing diagnostic
(`http_get_sha256` also no longer hashes a partial file as if it were the
object). `--retry-all-errors` also retries a deterministic 4xx, so a missing
object costs up to 31 s before it fails; `test-public-origin-iso` and
`promote-iso` carry `timeout-minutes: 60` and `30` so no retry chain can
hold a job open indefinitely. Range GETs keep their own attempt loop.

## Validation and evidence

`.github/workflows/validate.yml` runs on PRs, main pushes and manual
dispatch. Its shell-lint job runs `scripts/shellcheck.sh` (the same script
as `make verify`), which discovers tracked shell scripts by extension and
shebang and runs ShellCheck. The job also runs static and non-root fixtures.
It checks
the Firn catalog, the ISO publisher, Forky sentinel, the forky known-gap
classifier, policy as code, build
permissions, sysext behavior, retirement documentation, and other contracts.
The publication-guard job exercises BATS guard fixtures, no-NBC checks,
RequiredBy and runtime `/etc` guards, service and sysext tests, and
`test/retirement-plan-test.py`; some account provisioning fixtures use root
in disposable test roots. The bootc-secure-contracts job checks protected
CI wiring, static/negative artifacts, secure image contract and update fixtures,
`test/bootc-secure-docs-test.sh`, and publisher contracts. The
mkosi-config-sanity job runs summaries and
`check-profile-dependencies.sh` for all profiles. The installer-redirect
Worker job runs Node checks and a dry-run bundle deployment.

`nightly-compliance.yml` repeats secretless runtime `/etc`, ISO publication,
bootc publication and signed-sysext policy tests. Its `forky-freshness` job
runs `shared/bootc-secure/ci/check-forky-freshness.sh`, which fails when,
for a product, no `forky-publish.yml` run has passed the step that moves `:forky`,
forward or back, in the last 3 days. The error for a stale tag says
`held by FORKY_HOLD` if a publish job recorded a hold in that window
(ADR-0051). `nightly-compliance.yml` also calls
`action-pin-tags.yml`, which runs on pull requests that change
`.github/workflows/**`, `.github/actions/**` or the script itself:
`scripts/check-action-pin-tags.sh`, core ADR-0090's online check, resolves
each `# vX.Y[.Z]` pin comment to its upstream tag and checks each branch or
frostyard/core pin with GitHub's compare API. It needs the network and the
job token, so `make ci` does not run it. `test-bootc-secure.yml`
and `bootc-secure-nightly.yml` provide fixture coverage; fixtures do not
prove secure install or update on hardware. `test-install.yml` is a manual,
signature-verified bootc QEMU/KVM install test. It still requires an explicitly
selected, signed insecure image; the retired nightly workflow did not sign
its QA images. The pull-request mechanics build continues without publishing.
Minideb lab runs
(2026-10-24/25) gave VM fresh-install PASS evidence for Snow, Floe and
Sundog; Firn's enforced-Secure-Boot E2E has produced none (see
[testing](testing.md)). **Snowfield is untested on representative
Surface hardware; its catalog gate was waived.** Live signed update,
rollback, rotation and bootloader reconciliation require distinct installed
lifecycle evidence; see [secure operations](../bootc-secure-operations.md)
and [testing](testing.md).

## Dependency and maintenance workflows

`check-dependencies.yml` checks pinned direct downloads and image-tool pins. It no longer polls first-party suite `.deb` releases. Both suite jobs in `build.yml` still verify pins with attestation metadata before building (ADR-0024).
`check-packages.yml` opens PRs for external APT package changes and a
separate Forky systemd source-version sentinel in
`shared/download/forky-versions.json`. A Forky change requires repeating
the bootc/libostree bwrap build-root check, Issue 517 GPT-auto udev-rule
check and NvPCR-mask check before acknowledging it. The sentinel triggers
the four-profile bootc image matrix, not the sysext publisher.
`ai-fix-requested.yml`, `claude.yml`, `triage.yml` and `scorecard.yml` cover
issue automation, fleet marker, labels and supply-chain reporting; they do
not publish OS artifacts.

`risk-paths.yml` calls frostyard/core's reusable `pr-triage` workflow (core ADR-0068, ADR-0077, ADR-0078) on `pull_request_target`, pinned to a core commit. It reads `.github/risk-paths.json` at the base SHA, adds 1 level label, `level:L1` to `level:L4`, adds `risk:high` when the PR is L1 or L2, and removes `ready-for-human` when the head commit moves; it is not a required check. The list is schema version 2 (default L3) with a `level` on each glob: the list, both callers and `policies/**` are L2; see the list for the level of each other entry. Each `why` names a `protectedBoundaries` entry of `policies/agent-governance.json`; `test/risk-paths-test.py` enforces that, the level of the list and caller globs, and that each path of its coverage list (the signing keys, the update stager and its units, the checksum and attestation pins, the ESP library, the publication workflows and others) matches an L1 or L2 entry with the expected boundary, and it rejects stale entries. `build.yml` and `build-images.yml` ignore both files.

A PR that a workflow opens or updates with `GITHUB_TOKEN` starts no `pull_request_target` run, so `risk-paths.yml` never labels it. `pr-triage-dispatch.yml` is the second caller (core ADR-0087, `docs/specs/pr-triage.md` rule A2): on `workflow_dispatch` with the PR number in the required `pr` input, core's workflow runs only its `levels` step, reads the list at the PR's base SHA and adds the level label. It checks out nothing, its job grants only `contents: read` and `pull-requests: write`, and it pins the same core commit as `risk-paths.yml`. Each job of `check-packages.yml` and `check-dependencies.yml` that has a `peter-evans/create-pull-request` step grants `actions: write` and, after that step, runs `gh workflow run pr-triage-dispatch.yml` with `github.token` when the step output `pull-request-operation` is `created` or `updated`; the PR number reaches the command only through `env:`. A PR that `WORKFLOW_PAT` opens also starts `risk-paths.yml`; the second run sets the same label. `test/pr-triage-dispatch-test.py` (in `make verify` and `validate.yml`) fails when a PR step has no dispatch step after it, its job lacks `actions: write`, the caller leaves the rule A2 template, or its pin differs from the `risk-paths.yml` pin. It runs only on dispatch, so `build.yml`, `build-images.yml`, `test-bootc-secure.yml` and `forky-mechanics.yml` ignore it like every other workflow that never runs on push or a pull request; `test/workflow-path-filter-test.sh` finds each such workflow from its `on:` events and fails when one is missing from those lists.

Every tracked redirect Worker file except `package-lock.json` stays L1; `test/risk-paths-test.py` checks this coverage, exact npm-registry package/version tarball URLs and SHA-512 integrity.
Dependabot uses `lockfile-only` for in-range bumps (default L3) and opens no PR for major updates or security fixes outside the caret range.
Those need a hand PR changing the L1 `package.json`, which gets `risk:high`.

A lockfile-only bump is L3 but changes dev-dependency code (wrangler and its tree) that runs in the deploy job with the Cloudflare token; merging it to main triggers that deploy through the workflow's `paths` filter.
The registry-URL and SHA-512 checks do not stop a malicious release of a real package.

## Publishing targets

| Artifact | Destination | Mechanism |
| --- | --- | --- |
| EROFS sysexts | `repository.frostyard.org/ext/` | repogen R2 upload with signed checksums |
| Bootc desktop/server images | `ghcr.io/frostyard/` | Buildah package, Cosign-signed immutable digest, verified `latest` promotion |
| Forky test images (Floe, Snow, Snowfield, Sundog; all 4 automatically, 1 per dispatch) | `ghcr.io/frostyard/<product>:forky-<version>`, moving `:forky` | the same signed path, immutable tag, never `latest` (ADR-0038, ADR-0039); a publish run moves `:forky` after trixie's checks if the source advances or refreshes and the tag is not held (ADR-0051, ADR-0076); a `promote=true` dispatch moves it back (ADR-0040) |
| Package manifests | R2 manifests bucket | post-promotion upload |
| Firn installer ISO | `repository.frostyard.org/isos/native/v1/` | signed index, verified public origin and index-derived stable URL redirect |
