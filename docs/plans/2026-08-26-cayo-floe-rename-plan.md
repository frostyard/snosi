# Plan: Rename the cayo server image to floe

**Status:** In progress
**Last verified:** 2026-11-17
**Progress:** Phases 0 through 4 are complete. In Phase 5 the policy change
and its lab compatibility change merged on 2026-11-13, and the retirement
release R is published (see Phase 5). The two migrated hosts are out of
service, so their Phase 5 steps are dropped. The `AGENTS.md` scope count
([#1298](https://github.com/frostyard/snosi/issues/1298)) is corrected.
The GHCR `cayo` description and the removal of lab's retired-scope
allowance are not done.

<!--
Plans are updated as work lands: check off what shipped, renumber what moved.
Every phase MUST have a "Done when" — a demonstrable outcome, not an activity.
-->

This plan renames the headless server product from **cayo** to **floe** across
every surface that publishes, installs, updates, tests, or documents it:
snosi (both transports — bootc OCI and native A/B), the Firn installer ISO,
lab, pilothouse, firn, and the two websites. Only two real installs exist, so
the migration is coordinated directly with those operators rather than through
a deprecation program — but the *ordering* below is still mandatory, because
an installed system's signature-trust policy is baked into the image it is
currently running, and a mis-ordered cutover strands it.

**Name rationale (record in the ADR, Phase 0):** a floe is a flat slab of
floating sea ice — the load-bearing sheet that forms once conditions
consolidate. Snow and Floe come from the same water (same Debian core, same
snosi pipeline); snow consolidates into something denser, flatter, and
structurally sound enough to bear weight — which is what a headless container
host needs to be. One-liner: *"Snow falls, Floe holds you up."*

## The two ordering constraints everything hangs on

1. **Signature policy is enforced by the *running* image.** Installed bootc
   systems update by `podman pull` (which enforces the shipped
   `/etc/containers/policy.json`) followed by `bootc switch/upgrade`. The
   current policy accepts exactly `ghcr.io/frostyard/{cayo,snow,snowfield}`
   with `default: reject`. A cayo install therefore **cannot pull a floe image
   until it is first updated to a cayo build whose policy includes the floe
   scope**. So trust pre-staging (Phase 1) must publish *as cayo* and land on
   both installs *before* the rename release exists — after the rename merges,
   `cayo:latest` never updates again.
2. **The native A/B channel name is baked into installed disks.** On a
   `cayo-ab` install the partition labels (`cayo_<version>_r`), the sysupdate
   transfer patterns (`cayo-ab_@v_@u.root.raw.xz`), the entry-token
   (`cayo-ab_<version>`), and the R2 path (`os/native/v1/cayo/x86-64/`) all
   carry the name. There is no supported in-place channel rename: sysupdate's
   instance accounting keys on the label pattern, so a floe-named transfer
   does not recognize cayo-named slots. **Native installs migrate by
   reinstall from the new ISO** (acceptable at this install count), not by an
   update hop. Do not engineer a label-migration path.

Everything else — CI job names, guard lists, docs, downstream repos — renames
mechanically once these two are sequenced correctly.

## Phase 0 — Inventory and decision record (small)

- [x] Inventory (resolved 2026-08-26): one install is native `cayo-ab`
      (bjk's), which will be backed up and **reinstalled as bootc floe** —
      it leaves the native channel entirely. The other is bootc
      (minisnow, fresh 1.16.7). Remaining per-host check before Phase 3:
      `snosi-update-status` version and `snosi-etc-diff` drift worth keeping.
- [x] Record the rename as an org ADR in **frostyard/core** (it binds snosi,
      firn, lab, pilothouse, and the websites — per CLAUDE.md, decisions
      binding more than this repo go to core), including the name rationale
      above and the artifact-retirement decisions from Phase 5. Add the line
      to snosi's [docs/org-adrs.md](../org-adrs.md).
- [x] Decide and record in that ADR: old artifacts are **frozen, not
      deleted** — the archived pre-snosi `frostyard/cayo` repo stays archived
      and untouched; the GHCR `cayo` package keeps its digests (installed
      systems' rollback deployments reference them); `os/native/v1/cayo/` on
      R2 stays readable but stops receiving updates. Also record (resolved
      2026-08-26): fisherman, bootc-installer, and dakota-iso are dormant,
      inactive, and superseded — they get no rename work.
- [x] **Done when:** the org ADR is merged in core.

## Phase 1 — Trust pre-staging (publish as cayo, one small snosi PR)

The last cayo release, whose only job is to let installed systems trust floe.
With the inventory resolved, this phase gates exactly **one** host: the bootc
install (minisnow). The native cayo-ab machine reinstalls fresh in Phase 3
and never needs the pre-staged scope.

- [x] Add `ghcr.io/frostyard/floe` as a `sigstoreSigned`/`matchRepository`
      scope in `shared/bootc-secure/tree/etc/containers/policy.json`
      (exactly the precedent set when a fourth product was added). Keep the
      cayo scope. Do not touch
      `default: reject` or any transport stanza.
- [x] Update `test/bootc-container-policy-test.sh` expectations for the new
      scope; run it (fixtures) locally.
- [x] Merge ([#926](https://github.com/frostyard/snosi/pull/926));
      `build-images.yml` `secure-build` published new
      cayo/snow/snowfield `latest` (shared file — all three get the
      scope, which floe itself also needs later or floe installs could never
      take their own updates). Confirmed on `bgs-trashcan`, booted from cayo
      version `20260906134245` with the floe scope in its installed policy.
- [x] The bootc operator updates and reboots (hourly `bootc-update-stage` +
      natural reboot, or manually), then confirms
      `grep floe /etc/containers/policy.json`. Installed-host evidence was
      captured on `bgs-trashcan` before its successful switch to floe, and
      both maintainers accepted that evidence for Phase 1 sign-off on
      2026-09-07.
- [x] The escape hatch was not needed. If an install misses this window
      (discovered only after
      Phase 2): `/etc` is a persistent overlay, so the operator may manually
      append the floe scope to `/etc/containers/policy.json` — record it as
      expected drift. Prefer not to need this.
- [x] **Done when:** the bootc install is running a cayo deployment whose
      `/etc/containers/policy.json` contains the `ghcr.io/frostyard/floe`
      scope. Accepted complete by both maintainers on 2026-09-07.

## Phase 2 — The snosi rename PR (large, atomic)

One PR renames the product in-repo. It must be atomic because the
name-triggered publication guards (ADR-0006), the contracts test, and the
workflows all enumerate product names — a half-rename fails `validate.yml`.
Both a content inventory and a tracked-path inventory are mandatory:
`git grep -in cayo` finds contents, while
`git ls-files | grep -i cayo` finds names whose contents do not repeat the
product name. Classify every result as living (rename below) or historical
(retain per the docs rule below). Neither command substitutes for the other;
the load-bearing groups:

**Profiles and composition**
- [x] `mkosi.profiles/cayo` → `floe`, `cayo-ab` → `floe-ab`,
      `cayo-ab-raw` → `floe-ab-raw`; inside each: `ImageId=floe`,
      `Output=floe`/`floe-ab`, include paths.
- [x] `shared/composition/cayo/` → `floe/` (mkosi.conf, `var-outcomes.txt`,
      references in `var-audit.finalize`).
- [x] `shared/packages/cayo/` → `shared/packages/floe/`, and the include
      that consumes it: `shared/composition/cayo/mkosi.conf` line
      `Include=%D/shared/packages/cayo/mkosi.conf` becomes
      `%D/shared/packages/floe/mkosi.conf` in the renamed composition
      fragment. This is the server package set for BOTH transports (the
      composition fragment is the only consumer), so leaving it behind
      leaves a live cayo-named build path after the "atomic" rename. Also
      update the two comments that cite it as the firmware precedent
      (`shared/firn-installer/mkosi.conf`, `shared/native-installer/mkosi.conf`)
      and the README composition table row.
- [x] `shared/cayo/` → `shared/floe/` (postinst.chroot, tree — including
      `usr/share/cayo/bundles` → `usr/share/floe/bundles` and anything in
      `shared/scripts/common-postinst.sh` that names the path). The filename-
      only inventory must also rename
      `tree/usr/lib/systemd/system/journald.conf.d/10-cayo-bootc-persistent.conf`
      → `10-floe-bootc-persistent.conf`; the file itself contains no `cayo`
      string, so content search cannot find it.
- [x] Inside that tree, rename the live-media kernel-argument conditions
      `ConditionKernelCommandLine=!cayo-linux.live=1` →
      `!floe-linux.live=1` in all three units that carry it:
      `usr/lib/systemd/system/brew-setup.service`,
      `usr/lib/systemd/system/incus.socket.d/override.conf`,
      `usr/lib/systemd/system/docker.socket.d/override.conf`. The karg
      follows the `<ImageId>-linux.live=1` convention snow uses
      (`snow-linux.live=1`); nothing in-tree sets it, so the condition
      strings are the only thing to rename — and grep confirms it, since
      a `cayo-linux.live` left behind would silently never match a
      floe-identified live image.
- [x] `shared/native-ab/channels/cayo/` → `floe/`: repart labels
      `floe_%A_r` (+ verity partition config), `SplitName=floe_@v.root.raw`,
      and the three transfers — `Source Path=…/os/native/v1/floe/x86-64/`,
      `MatchPattern=floe-ab_@v…` / `Target MatchPattern=floe_@v_r`.
      Slot sizes are unchanged (same payload); update the name in
      `docs/native-ab-capacities.md`, not the numbers.
- [x] Root `mkosi.conf` / `mkosi.images/{base,gui-base}` references
      (comments and any Dependencies mentions).

**Trust and installer catalog**
- [x] `shared/bootc-secure/tree/etc/containers/policy.json`: floe scope is
      already present from Phase 1; **keep the cayo scope until Phase 5**
      (installed cayo systems still running pre-switch must keep updating…
      they won't get new cayo builds, but keeping the scope one release
      longer is free and removes a failure mode during the switch window).
- [x] Pin the temporary live-compatibility inventory through Phase 5. Outside
      historical files and dated evidence in living documentation, `cayo` is
      allowed in exactly these active code paths:
      the single `"ghcr.io/frostyard/cayo"` key in
      `shared/bootc-secure/tree/etc/containers/policy.json`, and the single
      `cayo` entry in `test/bootc-container-policy-test.sh`'s
      `SECURE_IMAGES` array and live-test allowlist. That array also includes
      floe and drives both loops plus the exact trusted-key assertion. Every other
      test fixture, live-test default, image ref, and payload identity moves to
      floe in this phase. Phase 5 removes this whole temporary allowlist; do
      not remove it sooner and strand a late cayo host.
- [x] `shared/firn-installer/catalog.json`: replace the bootc `cayo` entry
      with `floe` (`ghcr.io/frostyard/floe:latest`) and `cayo-ab` with
      `floe-ab`; same server `default_groups`. The ISO picker is driven by
      this snosi-owned file, not by a firn release, so the ISO republishes
      correctly from this PR alone (`build-installer-iso.yml` triggers on
      `shared/firn-installer/**`). Update and run
      `test/firn-catalog-test.sh`, including its `^cayo` server-product
      classifier; otherwise the renamed entry takes the desktop assertion
      branch and the test no longer validates the server groups.
- [x] Resolve the superseded-but-still-executable native installer in this
      repository. It is distinct from the dormant external
      fisherman/bootc-installer/dakota-iso projects: `just
      native-installer-iso` still builds it and `validate.yml` still tests
      its CLI and GUI. Keep the generic `native-installer`/`snosi-install`
      names, but rename its live product vocabulary and fixtures:
      `shared/native-installer/tree/usr/libexec/snosi-install` accepts
      `floe-ab`, derives bare `floe` and
      `os/native/v1/floe/x86-64`, and reports floe's server/flatpak and disk-
      size rules; the GUI self-check/default fixture offers `floe-ab`.
      Rename the path-only `test/cayo-ab-install-spike.sh` →
      `test/floe-ab-install-spike.sh` and update all comments/callers. Update
      `test/snosi-install-test.sh`, `test/snosi-setup-model-test.py`,
      `test/native-installer-e2e-test.sh`, and the installer ISO/config
      comments and fixtures. Do not freeze a reachable executable with stale
      cayo identities.

**CI, guards, Justfile**
- [x] `build-images.yml`: both matrix entries `profile: cayo` → `floe`.
- [x] `build-native-images.yml`: PR matrix entry, `build-cayo` →
      `build-floe` (env `PROFILE: floe-ab`, `PRODUCT: floe`), artifact names
      (`native-prepared-cayo` etc.), `promote-cayo` → `promote-floe`, the R2
      URL `os/native/v1/floe/x86-64`, the verify/summary loops' product
      lists. GitHub environments (`native-build`, `native-promotion`) are
      product-agnostic — no settings change.
- [x] `native-nightly.yml`: rotation (`Tue/Thu/Sat cayo-ab` → `floe-ab`) and
      the dispatch options list. The workflow was retired on 2026-08-28, so
      there is no live file to rename.
- [x] `bootc-secure-nightly.yml` / `test-bootc-secure.yml` /
      `build-mechanics.yml`: `PROFILE=cayo` defaults and any job matrices.
- [x] Guards: `check-bootc-publication-guard.sh` `profiles=(… floe …)`,
      `check-native-publication-guard.sh` `production_names=(floe-ab …)` and
      its `cayo-ab-raw` special-case path, `check-profile-dependencies.sh`.
      These must move in the same commit as the directory renames.
- [x] `Justfile`: `cayo`/`cayo-ab`/`_cayo`/`_cayo-ab` targets and any
      test-install/run-qemu defaults.

**Tests**
- [x] `test/native-ab-contracts-test.sh` + `test/native-ab-contracts-allow.txt`
      and the normative `docs/native-ab-contracts.md` (the naming contract
      itself changes: `floe`, `floe-ab`, `floe_<version>_r`,
      `floe-ab_<version>` entry-token, `os/native/v1/floe`).
- [x] The bootc-secure suites' `PROFILE=cayo|snow|snowfield` acceptance
      lists and defaults (`bootc-secure-spike/install/update/artifact/static`,
      `native-ab-secure-boot-test.sh`, `native-boot-smoke-test.sh`, etc.).
- [x] `test/workflow-path-filter-test.sh` and any other test pinning
      workflow content that names cayo jobs.
- [x] The filename inventory explicitly classifies
      `test/cayo-ab-install-spike.sh` as living and renames it as specified
      above. The old cayo ship-plan filenames under `docs/plans/` are
      historical and remain unchanged.

**Docs — living only**
- [x] Update: `CLAUDE.md`, `AGENTS.md`, `README.md`, `CONTRIBUTING.md`,
      `docs/installing.md`, `docs/design/*`, `docs/native-ab-contracts.md`,
      `docs/native-ab-publication.md`, `docs/native-ab-capacities.md`,
      `docs/bootc-secure-*.md` (the install contract's
      `PROFILE=cayo|snow|snowfield` grammar), `docs/snosi-kargs.md`,
      `docs/integration-contracts.md`, `.github/prompts/native-ab-change.md`,
      PR template, `docs/README.md` index (add this plan).
- [x] Do **not** rewrite ADRs, `docs/plans/2026-02-19-cayo-ship-*`,
      `docs/native-ab-prototype-history.md`, superpowers specs/plans, or
      `.memory/` history — they are historical record; the org ADR is the
      pointer from old name to new.
- [x] In living documentation, rename current interfaces but retain exact Cayo
      profile, artifact, and repository names in dated evidence and run records
      so their commands, logs, and git history remain traceable.
- [x] Append a `.memory/corrections.jsonl`-adjacent note only if something
      believed here turns out wrong; otherwise nothing (the repo records the
      rename itself).

**Verification before merge**
- [x] `mkosi --profile floe summary` and `--profile floe-ab summary` diff
      byte-clean (modulo Seed/tmpdir/Image Version) against pre-rename cayo
      captures — same composition, only names changed. Remember the
      `History=yes` gotcha: `sudo rm -f .mkosi-private/history/latest.json`
      before capturing.
- [x] Local `just floe` build; full `validate.yml` suite green; fixture
      suites for every touched test. Bare-metal evidence on 2026-09-06 used
      Cayo host `bgs-trashcan`: because `just` was not installed, it ran the
      exact `_floe` recipe (`mkosi clean -ff`, then
      `mkosi --profile floe build`) with the repository-pinned mkosi. The
      resulting rootfs and locally packaged mechanics OCI image both passed
      the Floe identity, target `bootc`, and signature-policy checks.
- [x] Re-run both inventories. Every remaining content or path hit is listed
      in either the historical exclusions above (including this rename plan
      and the old ship plans) or the exact temporary policy/policy-test
      allowlist above. No other active build, test, installer, or payload path
      retains cayo.

**Post-merge, first main-branch run**
- [x] `build-images.yml` publishes and signs `ghcr.io/frostyard/floe`
      (version tag + `latest`); `build-native-images.yml` promotes
      `os/native/v1/floe/x86-64/` with a signed index;
      `build-installer-iso.yml` republishes the ISO whose picker offers
      floe/floe-ab. This landed from
      [#929](https://github.com/frostyard/snosi/pull/929).
- [x] **GHCR gotcha:** the first push creates a *new* package that defaults
      to private (CI verification passes because it authenticates). Set
      `ghcr.io/frostyard/floe` public in org package settings and confirm an
      unauthenticated `podman pull ghcr.io/frostyard/floe:latest` succeeds.
      Anonymous access and signature-policy acceptance were proved by the
      successful `bgs-trashcan` switch.
- [x] **Verification deliberately deferred (maintainer decision,
      2026-09-07): Cloudflare cache rule.** Before the first `floe-ab`
      promotion, confirm
      the exact-name cache-bypass rule covers
      `os/native/v1/floe/x86-64/SHA256SUMS` and `SHA256SUMS.gpg`. Add the new
      prefix if the dashboard rule enumerates product paths. Published Floe
      index requests work, so the maintainers accepted the functional result
      without a manual Cloudflare dashboard inspection. Keep this step for a
      later cache-policy audit.
- [x] **Done when:** an anonymous pull of `ghcr.io/frostyard/floe:latest`
      passes signature policy on a Phase-1-updated host, the floe-ab index
      at `https://repository.frostyard.org/os/native/v1/floe/x86-64/` is
      served and GPG-verifiable, and the new ISO boots to a picker offering
      floe. Both maintainers accepted Phase 2 as complete on 2026-09-07; the
      live lab consumption check remains in Phase 4.

## Phase 3 — Migrate the two installs (small, coordinated)

Both maintainers accepted the migration phase as complete on 2026-09-07. The
N+1 and native-channel checks remain below, but are marked as verification
deliberately deferred. They remain useful operational tests, but they do not
gate this one-time rename.

- [x] **The bootc install** (minisnow):

      ```
      sudo podman pull ghcr.io/frostyard/floe:latest
      sudo bootc switch --transport containers-storage ghcr.io/frostyard/floe:latest
      sudo systemctl reboot
      ```

      The pull enforces the Phase-1 policy; after reboot the steady-state
      spec follows floe and `bootc-update-stage` continues unmodified
      (same containers-storage flow, new repository). Verify
      `snosi-update-status` shows the floe image and a later
      `outcome=current|staged` check against the floe registry entry. The
      switch path was also proved on `bgs-trashcan`, where `/etc/os-release`
      reported `IMAGE_ID=floe` after reboot.
- [x] Keep the cayo deployment as the rollback slot until the operator
      confirms stable (this is why cayo GHCR digests are not deleted).
- [x] **The native cayo-ab install** (bjk's, decided 2026-08-26): back up
      `/etc` drift worth keeping (`snosi-etc-diff`) and `/var` data, then do
      a **fresh bootc floe install** from the new ISO (family `bootc`, floe
      picker entry) and restore data. The machine leaves the native channel
      entirely — no update-path migration exists or should be built
      (constraint 2 above). Note this leaves `floe-ab` publishing with zero
      known installs; nightlies and lab's install lanes remain its coverage.
- [x] **Verification deliberately deferred (maintainer decision,
      2026-09-07): Publish floe N+1.** The Phase 2 merge publishes exactly one
      signed floe version (call it N); a subsequent staged update cannot be
      demonstrated until a second one exists. After BOTH machines are
      booted on floe, publish N+1: either the next unrelated main-branch
      merge that triggers `build-images.yml`, or a manual
      `workflow_dispatch` of `build-images.yml` on `main` (protected
      `secure-build` — pushes/signs the immutable version digest, verifies
      it, then moves `latest`). Record N+1's 14-digit
      `org.opencontainers.image.version` and its immutable digest from the
      run. Do this *after* the reinstall, not before: the ISO pulls
      `floe:latest`, so a host installed after N+1 lands on N+1 and would
      then need an N+2 to prove the same thing.
- [x] **Verification deliberately deferred (maintainer decision,
      2026-09-07): Verify N+1 lands on each host through the normal path.** On
      each machine: wait for the hourly `bootc-update-stage.timer` or run
      `sudo /usr/libexec/bootc-update-stage`; confirm
      `/run/snosi/update-check` reads `outcome=staged` and
      `remote_version=<N+1>`, and `/run/snosi/update-staged` records N+1's
      digest (capture it now — the applying reboot clears the file);
      `snosi-update-status` shows the floe image staged. Reboot (natural or
      manual, never forced by the stager). After reboot: `snosi-update-status`
      running version is N+1, `bootc status` booted image is
      `ghcr.io/frostyard/floe` at the digest captured pre-reboot, and the
      rollback deployment is floe N (cayo is no longer in `bootc status` on
      the migrated bootc host). Compare *versions* across sources and
      digests only within the same host's containers-storage — the same
      build has a different digest per transport.
- [x] **Verification deliberately deferred (maintainer decision,
      2026-09-07):** `floe-ab` gets its own N+1 from its own
      `build-native-images.yml` run
      (the same main merge, or a separate `workflow_dispatch` of that
      workflow — dispatching `build-images.yml` does not run it), verified
      by that workflow's public-origin index check
      and boot smoke test plus lab's floe-ab install lane (Phase 4) — there
      is no floe-ab install to stage it onto (Phase 3 leaves the native
      channel with zero known installs).
- [x] **Done when:** both machines are booted on floe (`IMAGE_ID=floe` in
      `/etc/os-release`), each has taken floe N+1 — one version newer than
      the floe version it first booted — through the normal stager and a
      reboot, with running version and booted digest verified as above, and
      rollback to cayo is confirmed no longer needed. The maintainers accepted
      the phase without requiring the retained N+1 verification steps above.

## Phase 4 — Downstream repos (parallelizable after Phase 2 publishes)

Ordered only by "the artifact must exist before the consumer points at it";
within that, these are independent. In **each** checkout, begin and end with
both complete tracked inventories:

```
git grep -in cayo
git ls-files | grep -i cayo
```

The following lists are the 2026-08-28 baselines. New hits discovered at
implementation time must be classified in the same PR rather than ignored
because they are absent from this snapshot.

- [x] **lab repository changes** (points at published artifacts — merge only
      after Phase 2's first publication): the content inventory has 15 files
      and the only
      filename hit is `manifests/image-poll-cayo-latest.yaml`. Rename that
      manifest to floe (image ref, CronWorkflow name, and state key
      `digest-cayo-latest` → `digest-floe-latest` in
      `manifests/image-polling-digests.yaml`). Update the living surfaces:
      `Justfile`, `README.md`, `argo/firn-install-test.yaml`,
      `argo/snosi-install-test.yaml`, `argo/snosi-disk-boot-test.yaml`, and
      `argo/workflow-templates/{run-incus-install-tests,run-incus-disk-tests,run-container-tests,run-firn-install-tests}.yaml`.
      In `docs/roadmap.md`, change current tables/commands but retain dated
      evidence as historical. Leave `docs/adr/{0002,0006}-*.md` and
      `site/src/data/runs.json` unchanged as decision/run history. Run
      `just validate` and `just site-build`. Merged as
      [lab #119](https://github.com/frostyard/lab/pull/119).
- [x] **Lab runtime verification:** run the floe image poll, the published
      `floe-ab` disk-boot lane, and the Firn install matrix against the
      published artifacts. The checked-in submit runs all ten active cells;
      record the four Floe cells separately in the result. Keep the procedures
      in the sibling lab repository's `argo/snosi-disk-boot-test.yaml`,
      `argo/firn-install-test.yaml`, and their referenced WorkflowTemplates.
      This is the only remaining Phase 4 item as of 2026-09-07.
      **Result 2026-11-13: PASS.** The lanes changed after 2026-09-07:
      - The `floe-ab` disk-boot lane no longer exists. snosi
        [ADR-0018](../adr/0018-remove-native-ab-and-nbc-lanes.md) removed
        `floe-ab` and its publication, and lab
        [ADR-0020](https://github.com/frostyard/lab/blob/main/docs/adr/0020-retire-the-native-ab-and-live-iso-vm-lanes.md)
        retired the lane. Superseded, not run.
      - Image poll: the `image-poll-floe-latest` CronWorkflow polls
        `ghcr.io/frostyard/floe:latest` every 3 hours. Its 18:20Z run
        `image-poll-floe-latest-1794594000` found a new digest
        (`sha256:f6bb32f1…`, version `20261113165137`) and its smoke suite
        gave `15 passed, 12 skipped`. The 2 runs before it (12:20Z, 15:20Z)
        succeeded with no digest change.
      - Firn install matrix: the active matrix in lab
        `argo/firn-install-test.yaml` has 3 Floe cells, all bootc with
        Secure Boot off (the ab family left the lane). Each ran as a lab dev
        Workflow (`dev-firn-install-*`, label `snosi.io/trigger=dev`, lab
        `576736fd`, unchanged main; no publish, no tag move) with ISO
        `snosi-installer_20261113193003_x86-64.iso` (SHA-256
        `9712ad49…95d0ba` from the GPG-verified signed index) and Firn
        0.12.0. Every cell installed, booted with `osrelease=floe`,
        `fsverity_errors=0` and an active login, and matched the pinned
        digest:

        | Cell | Run | Floe digest (version) | Result |
        | --- | --- | --- | --- |
        | `none` | `dev-firn-install-b745r` | `sha256:d52faed4…` (`20261113191703`) | `PASS: bootc/floe/none/sb=false` |
        | `tpm2-luks` | `dev-firn-install-r6z6w` | `sha256:d52faed4…` (`20261113191703`) | `PASS: bootc/floe/tpm2-luks/sb=false` |
        | `luks-passphrase` | `dev-firn-install-xk96c` | `sha256:228a3c0b…` (`20261113200632`) | `PASS: bootc/floe/luks-passphrase/sb=false unlock=serial-passphrase prompts=1` |

        The first `luks-passphrase` run, `dev-firn-install-shgtd`, ended
        `FAILED: boot:digest_mismatch`: `floe:latest` moved to
        `20261113200632` during the run and Firn installs `:latest`, so the
        installed digest was newer than the pinned one. The rerun pinned the
        new digest and passed. That is a lane race, not a Floe defect.
      Argo keeps these Workflows for 7 days (success) or 30 days (failure);
      this table is the durable record. An anonymous `skopeo inspect` of
      `ghcr.io/frostyard/floe:latest` (empty auth file) also succeeded.
- [x] **firn**: the content inventory has 19 files and no filename hits.
      Rename all living source and test identities:
      `internal/tui/{catalog.go,catalog_test.go}`,
      `internal/bootcimg/storage.go`, `internal/trust/{trust.go,trust_test.go}`,
      `internal/sysconfig/{user.go,overlay_test.go}`,
      `internal/steps/{bootc.go,ab_test.go}`,
      `internal/recipe/recipe_test.go`, `cmd/firn/tui_test.go`, and
      `test/{e2e-bootc.sh,e2e-bootc-secure.sh,e2e-ab.sh,e2e-tui.sh}`.
      The catalog expects bootc `floe` and native `floe-ab`; generic trust
      derivation must resolve `floe-ab` to `os/native/v1/floe`. Update only
      living commitments in `docs/plans/roadmap.md`; retain ADRs 0003, 0004,
      and 0012 as history. Run `make ci` and the affected E2E fixture/default
      checks. Cut a firn release so the next ISO build ships a matching
      fallback catalog (not blocking — the ISO picker is snosi's
      `catalog.json`). Merged as
      [firn #94](https://github.com/frostyard/firn/pull/94).
- [x] **pilothouse**: the content inventory has six files and no filename
      hits. Rename demo identities in `internal/modules/fleet/module.go` and
      `views.templ`; update `module_test.go`, `views_test.go`, and the
      placeholder hostname in `cmd/pilothouse/listen_test.go`; regenerate
      `views_templ.go`; and rewrite `docs/branding.md`'s intentional-
      occurrence allowlist so it no longer blesses cayo. Run `make ci`.
      Merged as
      [pilothouse #204](https://github.com/frostyard/pilothouse/pull/204).
- [x] **updex, reviewed with no product rename:** seven `cayo` occurrences
      remain in test-only synthetic transfer and `os-release` fixtures. They
      exercise generic parsing and native-transfer exclusion; Updex has no
      Cayo-specific catalog, artifact path, or product behavior to rename.
- [x] **frostyard.github.io**: the content inventory has eight files; the two
      tracked path hits are the `_index.md` files under
      `content/docs/images/server/cayo/` and its `cayo-loaded/` child. Move
      the living server page to floe and retire the obsolete loaded-variant
      page per the current sysext model. Preserve redirects from exactly the
      old routes `/docs/images/server/cayo/` and
      `/docs/images/server/cayo/cayo-loaded/`; after the move, those redirect
      source strings in the redirect definitions are the only permitted live
      `cayo` occurrences in this repository outside the historical files
      classified below.
      Update `content/docs/{status.md,images/_index.md,images/server/_index.md}`
      and `templates/pages/home.templ`; retain the two dated site plan files
      as history. Run `just test` and `just build`. Verify the deployed
      `/docs/images/server/cayo/` URL redirects to
      `/docs/images/server/floe/`, the retired loaded route redirects to its
      selected living floe destination, and both destinations return 200.
      Merged as
      [frostyard.github.io #1](https://github.com/frostyard/frostyard.github.io/pull/1).
- [x] **frostyard-org**: the content inventory has three files and the only
      filename hit is `src/pages/cayo.astro`. Rename it to `floe.astro`,
      update `src/pages/index.astro` and `README.md`, and add an explicit
      `/cayo` → `/floe` redirect. The redirect definition's source string
      `/cayo` is the only permitted live `cayo` occurrence in this repository
      after the rename. Run `npm ci && npm run ci`. Verify the deployed
      `/cayo` URL redirects to `/floe` and the destination returns 200.
      Merged as
      [frostyard-org #10](https://github.com/frostyard/frostyard-org/pull/10).
- [x] **fisherman / bootc-installer / dakota-iso**: dormant, inactive,
      superseded (confirmed 2026-08-26) — no rename work. Their stale cayo
      references are historical record, like the archived `frostyard/cayo`
      repo.
- [x] **Done when:** lab's floe poll + install lanes are green against
      published floe artifacts; every downstream repository's test/build
      gate above passes; all three old website routes redirect to living floe
      destinations that return 200; and both content and filename inventories in
      all five repositories return only the explicitly historical records
      classified above plus the three exact permanent website redirect-source
      strings (`/docs/images/server/cayo/`,
      `/docs/images/server/cayo/cayo-loaded/`, and `/cayo`) in their redirect
      definitions. No other live downstream occurrence is allowed.
      Every clause except the lab runtime verification is accepted complete by
      both maintainers as of 2026-09-07. The lab runtime verification passed
      on 2026-11-13 (above). Lab's bootc lifecycle lane also names
      `ghcr.io/frostyard/cayo` as the one retired scope it allows in a
      tested policy ([lab #234](https://github.com/frostyard/lab/pull/234));
      that compatibility entry goes away in Phase 5, like snosi's own
      temporary policy allowlist.

## Phase 5 — Retirement (small, after Phase 3 sign-off)

- [x] snosi PR: remove the `ghcr.io/frostyard/cayo` scope from
      `policy.json` and remove cayo from the policy test's `SECURE_IMAGES`
      array (floe/snow/snowfield remain). Done 2026-11-13 in
      [#1299](https://github.com/frostyard/snosi/pull/1299). Since ADR-0025
      the scope lives in 2 files with equal
      `transports.docker` blocks: the strict update policy
      `shared/bootc-secure/tree/usr/lib/snosi/containers/bootc-policy.json`
      (`default: reject`) and the system policy
      `shared/bootc-secure/tree/etc/containers/policy.json`
      (`default: insecureAcceptAnything`). The PR removes the scope from both.
      Sundog is now the fourth product: the scopes and `SECURE_IMAGES` are
      floe, snow, snowfield and sundog. Effect: `bootc-update-stage` refuses
      every cayo image. A manual pull of `ghcr.io/frostyard/cayo` by a caller
      that reads the system policy is no longer signature-checked, like any
      repository outside the Frostyard scopes (ADR-0025, Consequences).
- [x] Merge the lab compatibility change first:
      [lab #234](https://github.com/frostyard/lab/pull/234) (merged
      2026-11-13, before #1299). Before it, the
      bootc lifecycle lane required the update policy's scopes to equal a
      fixed set that included cayo, so an image without the cayo scope
      failed `policy`. lab #234 requires the 4 product scopes and allows
      only cayo as an extra, so images on both sides of this change pass.
- [x] Merge [#1299](https://github.com/frostyard/snosi/pull/1299) (after lab
      #234) and let the protected `secure-build` publish the signed
      **retirement release** (call it R). Record R's 14-digit image version
      and immutable digest from the successful run; verify `floe:latest`
      resolves to that digest.
      Published 2026-11-13. The `Build Image Variants` run of bdd3024
      ([43520266749](https://github.com/frostyard/snosi/actions/runs/43520266749))
      published floe and sundog; the merge of
      [#1292](https://github.com/frostyard/snosi/pull/1292) cancelled its
      snow and snowfield legs and its release job. The run of 797038c8,
      which contains bdd3024
      ([43525385507](https://github.com/frostyard/snosi/actions/runs/43525385507)),
      passed all four `secure-build` legs and the release job (GitHub
      release `2026-11-13.5`). R, the first image of each product without
      the cayo scope:

      | Product | R version | R digest | Run |
      | --- | --- | --- | --- |
      | floe | `20261113223657` | `sha256:443e49f9b18d1ee5fd687c0757062529e61395035c3df2fcea344c52231591c0` | 43520266749 |
      | sundog | `20261113223651` | `sha256:05f5aa0e509a36049a1b4446cbdd5c4e518333bac68d855f271ab243abfad020` | 43520266749 |
      | snow | `20261113231606` | `sha256:fdf5a17c6b1e9e4c49c4c553e13eeae6a1f37ea2d118c3ad155ed69b8371befa` | 43525385507 |
      | snowfield | `20261113232318` | `sha256:8513d9502982209b494edbff848555de5f322562d3acf0259ba908e2c6127d99` | 43525385507 |

      `floe:latest` resolved to the floe R digest after run 43520266749.
      Run 43525385507 then promoted floe `20261113232607`
      (`sha256:9f914554a0c56b1bd2a6a6d121a607ff7371f93b15dcf1e9054ac6868b34c1a6`)
      and sundog `20261113231449`
      (`sha256:df7b09045eb89544278a09579ec38034ebc4fa0d195792f0394c29e0d8b9792e`)
      to `latest`; both are later than R. On 2026-11-13, after both runs,
      each `latest` tag resolved to the digest that its last run promoted.
- [ ] Later follow-up, after R is published and every image that lab tests
      is R or later (no cayo scope): remove lab's retired-scope allowance
      (`RETIRED_SCOPE` in
      `argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml`). The
      lifecycle lane checks the guest policy on both image N and image N+1
      of its manifest, so the allowance stays in use while a lane manifest
      can name a pre-R image as N. On 2026-11-13 snow and snowfield have no
      release after R, so their image before `latest` still has the cayo
      scope. Remove the allowance only when each product has a release after
      R and no lane manifest names a pre-R image.
- [ ] **Dropped 2026-11-13:** both migrated hosts (minisnow and
      `bgs-trashcan`) are out of service, so no host is left to stage R or
      to reconcile. This step and the next stay as the procedure for a host
      that still runs a pre-R image. Stage and boot R on **both** migrated
      hosts through the normal floe update path. On each host require
      `outcome=staged`,
      `remote_version=<R>`, and R's host-local containers-storage digest in
      `/run/snosi/update-staged`; capture the digest before reboot. After
      reboot, require `snosi-update-status` to report running version R and
      `bootc status` to report the captured digest as booted. Do not run
      `snosi-etc-diff --restore` before these checks: floe N+1's pristine
      image policy still contains the cayo scope and would copy that scope
      back into the persistent overlay.
- [ ] **Dropped 2026-11-13** (hosts out of service). Only after both hosts
      are verified booted on R, reconcile the Phase 1
      escape hatch on **both** migrated hosts. First run
      `snosi-etc-diff /etc/containers/policy.json`; if the operator installed
      the manual whole-file override, restore the current image copy with
      `sudo snosi-etc-diff --restore /etc/containers/policy.json` rather than
      editing the persistent overlay a second time. Verify the effective
      file with `jq`: `ghcr.io/frostyard/floe` is still
      `sigstoreSigned`/`matchRepository` and `ghcr.io/frostyard/cayo` is
      absent. Since ADR-0025 the system file's `default` is
      `insecureAcceptAnything`; the strict update policy
      `/usr/lib/snosi/containers/bootc-policy.json` keeps `default: reject`,
      sits in immutable `/usr` and must also lack the cayo scope on R.
      Confirm the file no longer appears in `snosi-etc-diff`. This step is required even if neither operator
      remembers using the escape hatch; persistent `/etc` drift does not
      disappear when the image policy changes.
- [ ] Edit the GHCR `cayo` package description to "renamed to floe
      (2026-08); frozen" — keep digests indefinitely (cheap, and rollback
      deployments reference them).
- [ ] Leave `os/native/v1/cayo/` on R2 as-is (frozen); optionally add a
      `RENAMED-to-floe` marker object. Do not break old signed indexes.
- [ ] Update the user-memory note (`minisnow` etc.) and close the tracking
      issue with links to the ADR. No tracking issue exists in snosi (search
      of 2026-11-13); only the user-memory note remains.
- [x] Corrected `AGENTS.md` from "the five" Frostyard scopes to four in
      this change, now that #1299 merged:
      [#1298](https://github.com/frostyard/snosi/issues/1298).
- [ ] **Done when:** the retirement release R is published from the merge
      of #1299, the GHCR `cayo` package description says it is frozen and
      renamed to floe, `AGENTS.md` counts the Frostyard scopes correctly
      ([#1298](https://github.com/frostyard/snosi/issues/1298)), and lab's
      `RETIRED_SCOPE` allowance is removed. The R2 marker (optional) and the
      user-memory note are not part of this condition. The two migrated hosts
      are out of service and are not part of it either (dropped 2026-11-13;
      the earlier condition also required both hosts booted on R with no
      policy-file drift and a full floe update cycle on each).

## Open questions

None — the install-inventory and dormant-repo questions were resolved
2026-08-26 and their answers are recorded in Phases 0, 3, and 4.

## References

- Naming/path contracts the rename rewrites:
  [native-ab-contracts.md](../native-ab-contracts.md),
  [native-ab-publication.md](../native-ab-publication.md),
  [bootc-secure-install-contract.md](https://github.com/frostyard/snosi/blob/98bfa212/docs/bootc-secure-install-contract.md)
- Guard design: [ADR-0006 name-triggered publication guards](../adr/0006-name-triggered-publication-guards.md)
- Precedent for adding a policy scope + new product end-to-end: the
  fourth-product work of 2026-08 (plan since removed with the product)
