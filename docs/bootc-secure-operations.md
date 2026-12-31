# Bootc Secure Operations Runbook

> [!WARNING]
> Implementation and fixture contracts are complete, but production support is
> withheld pending update, recovery, rotation, reconciliation, and
> representative Snowfield hardware evidence. Firn owns fresh secure bootc
> installation; its E2E/lab matrix is planned, not completed installation evidence.
> Fixture success is not live lifecycle evidence.

This is the normative operator entry point for the secure bootc path. It applies
only to fresh `floe`, `snow`, `snowfield`, and `sundog` installs: all four
OCI profiles include `shared/bootc-secure/mkosi.conf`. Firn consumes the
shipped schema-1 [bootc-secure.json](../shared/bootc-secure/tree/usr/lib/snosi/bootc-secure.json):
it checks the OCI capability label/value and Secure Boot chain shape and reads
the MOK certificate path. Firn does not enforce the legacy installer version
floors. Snosi assembly still requires `installer.minimum_versions.bootc` to
match `assembly.bootc_version`. See the
[assembly compatibility contract](bootc-secure-assembly-compatibility.md).
Decision records: [ADR-0008](adr/0008-digest-first-release-latest-is-promotion.md)
(digest-first publication) and
[ADR-0010](adr/0010-credential-handoff-paths-not-bytes.md) (credential
handoff).

## Support Status

Secure image assembly, static contracts, fixture contracts, and CI mechanics are
implemented. Firn is the sole secure bootc installer under core ADR-0031.
Firn's enforced-Secure-Boot E2E has produced no evidence yet. Minideb
lab runs (2026-10-24/25) gave VM fresh-install PASS evidence for Snow, Floe
and Sundog (see [testing](design/testing.md)). This is
not hardware qualification, nor encrypted-unlock or lifecycle evidence.
Production support still requires authorized signed secure N/N+1/N+2
and transition OCI artifacts, a Firn-native Snosi lifecycle lane, and
representative Snowfield hardware results. Do not use an image unless inspection confirms
`io.snosi.bootc.secureboot-capable=true` and
the `io.snosi.bootc.secureboot-assembly` label equals `assembly.compatibility`
in `shared/bootc-secure/tree/usr/lib/snosi/bootc-secure.json`.

The [manual Snow bootc lab handoff](specs/bootc-secure-lab-handoff.md) specifies
a **planned**, non-release-gating first Firn-native N → signed N+1 → rollback N
proof. Its CI manifest fixture is shape-only; no actual N/N+1 producer or
retained VM result is supplied here. Update and rollback remain BLOCKED/unproven
until independent cryptographic, stage, fresh-boot, TPM and persistence evidence
is retained. This narrow run cannot clear recovery, rotation, reconciliation,
Snowfield hardware, or production-support gates.

## Trust Boundaries

The trust chain is Microsoft UEFI db to Debian shim, then an enrolled MOK to
systemd-boot and Type #2 UKIs. Signed PCR 11 policies authorize TPM unlock
without raw-PCR pinning. The external recovery passphrase independently
authenticates LUKS. The committed Cosign public key and repository-scoped
containers policy authenticate OCI pulls. The UKI `composefs=` value binds the
booted code to the authenticated deployment content.

Two containers policies ship, and they differ in scope (ADR-0025).

The strict update policy `/usr/lib/snosi/containers/bootc-policy.json` lives in
immutable `/usr`. It rejects every unlisted image and accepts only the four
`sigstoreSigned` Frostyard scopes. `bootc-update-stage` passes it to Podman with
`--signature-policy`. Root dotfiles and `/etc` drift cannot weaken it. That
pull is the gate: bootc then stages from local storage only.

The stage is two-phase, because bootc resolves the mutable local tag again and
another root process can retag between the check and the stage. The stager
stages locked (`--download-only`), then checks the staged digest. A locked
deployment is never finalized at shutdown. Only a matching deployment is
unlocked with `bootc upgrade --from-downloaded`, which performs no new fetch. A
mismatch stays locked, so it never applies, and the next run replaces it.
A locked deployment whose digest equals the verified update is unlocked on
the next run that checks the registry, even when an operator staged it with
`--download-only`. Snow and Snowfield
[defer scheduled checks on metered connections](installing.md#after-installation).
To hold scheduled OS updates, mask `bootc-update-stage.timer`.

Stager runs are serialized by a lock in `/run/snosi`, so two runs cannot
interleave their stage and unlock. An operator who runs `bootc switch` or
`bootc upgrade` by hand at that moment is a trusted root action and is not
covered by the lock.

The system policy `/etc/containers/policy.json` accepts ordinary workload
images by default. It keeps the four Frostyard scopes `sigstoreSigned`. A
caller that pulls a Frostyard product repository by name still verifies its
signature. Any process with a `$HOME/.config/containers/policy.json` reads that
file instead, as on stock Debian. No image creates such a user file; the
retired provisioning rule never ran
([#1265](https://github.com/frostyard/snosi/issues/1265),
[policy-scope plan, Phase 3](plans/2026-10-29-container-policy-scope-plan.md#phase-3--retire-rootless-provisioning-done)).

The system policy does not protect manual operations. A manual `bootc switch` to
a foreign registry image is no longer refused by policy. Protection there is
weaker: the stager refuses to auto-update from that image and records
`outcome=failed` on every run, which the motd and `snosi-update-status` show.
The Secure Boot result for such an image is unproven (ADR-0025 Phase 4). Do not
claim it as a safeguard. Manual pulls of lookalike repositories
(`ghcr.io/frostyard/snow-x`) are unverified; the stager still refuses them.

A root `~/.config/containers/registries.d` hides the sigstore attachments. The
stager then fails closed: its pull fails and every run records `outcome=failed`.
Fail closed is the decided behaviour for that case.

Private MOK and PCR keys never enter OCI images or installed systems.
The recovery credential is separate from signing authority and never belongs in
an OCI image, recipe, log, provenance record, firmware variable, or retained
test state.

That statement covers Frostyard release-signing identities. The optional
machine-local key created by `snosi-kargs key generate` is a separate operator
choice stored under `/var/lib/snosi/kargs/`; it never becomes release authority
and carries the wider local trust warning documented in
[`docs/snosi-kargs.md`](snosi-kargs.md).

## Build Modes And Publication

PR mechanics builds are secretless and may only create images labelled insecure.
Protected `secure-build` is the only publisher of user-facing secure OCI images:
it materializes the
production identities only for local assembly and validation, verifies an
immutable version digest before moving `latest`, deletes credentials before any
registry write, and then advances the tracking tag.

`forky-publish.yml` publishes forky **test images** of Floe, Snow, Snowfield
and Sundog from main: all 4 on an automatic run, on a push that starts
`build-images.yml` and on a daily schedule, and 1 product on a manual dispatch
([ADR-0038](adr/0038-publish-signed-forky-test-images.md),
[ADR-0039](adr/0039-publish-forky-test-images-of-every-product.md),
[ADR-0050](adr/0050-publish-forky-images-automatically.md)). When, for a
product, no `forky-publish.yml` run has passed the step that moves `:forky` for 3 days,
`forky-freshness` in `nightly-compliance.yml` fails and names the product: open
the latest runs to see at which step they stopped, or, when the message says
`held by FORKY_HOLD`, see if the hold is still needed. Fresh automatic runs
take turns with one replaceable waiting run. Before the immutable push, each
product reads the digest behind `:forky` and checks its source commit: the run
must advance it or refresh the same source with a newer image version
([ADR-0076](adr/0076-advance-forky-without-waiting-for-main.md)). An unreadable digest or
source fails before the push. Restore a missing or unusable tag with a verified
promotion dispatch to a retained image with a readable source. Do not rerun an
old run; dispatch a fresh one from main. Do not cancel a publish job that has
started: a cancel between push and signature can leave an unsigned tag. The
workflow runs
the same signed path with `SNOSI_BOOTC_SECURE_SUITE=forky`, which selects the
forky contract
(`shared/bootc-secure/suite/forky/tree/usr/lib/snosi/bootc-secure.json`), and
pushes an immutable `forky-<version>` tag. After the checks that `latest`
needs on trixie, it moves `:forky` of that product to the new digest, unless the
tag is held
([ADR-0051](adr/0051-move-the-forky-tag-automatically.md)). It never moves
`latest`, and `promote-published-image.sh` refuses a forky promotion. Its
assembly label equals `assembly.compatibility` in the forky contract, not the
trixie one. `:forky` is a preview stream with no support claim, and a
`forky-<version>` tag gets no updates.

To move `:forky` back to an earlier image, do these 2 steps in this order:

1. Set the hold: give the variable `FORKY_HOLD` of the environment
   `native-build` a value, for example `true` (Settings, Environments,
   native-build, Environment variables). Any value holds, `false` too. A publish
   job that starts after this does not move `:forky`.
2. Promote the earlier image: dispatch `forky-publish.yml` from main with
   `promote=true` and the known-good `forky-<version>` tag as `source_tag`,
   once for each affected product. It verifies the signature and the version of
   that digest, builds nothing and writes no other tag
   ([ADR-0040](adr/0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md)).

The promotion can wait behind publish jobs of its product; each has a limit of 2
hours. Let them finish. A publish job that started before the hold can still move
`:forky` forward, and the promotion then moves it back. After setting the hold,
check once that the summary of the next publication says `held by FORKY_HOLD`.
Wait until a promotion has ended before the next one of the same product: GitHub
does not promise the order of 2 that wait.

After the fix is on main, delete the variable.

Never delete the tag or a package version in the GHCR UI. A machine that
already booted the bad image goes back with `sudo bootc rollback`.

GitHub's `native-build` environment must be restricted to protected/default
branches and have no required reviewer. Root Skopeo receives the Docker login auth file explicitly through --src-authfile.
Every GHCR read and write in secure verification and promotion receives the Docker login config explicitly.
Pinned Cosign receives registry auth through command-scoped DOCKER_CONFIG.
The Docker auth file from `docker/login-action` must be directly consumable by
root Skopeo without user-scoped credential-helper state; otherwise verification
fails closed. The next protected run remains the live proof. Do not rely on
inherited `XDG_RUNTIME_DIR`, root Buildah credentials, or registry visibility as
the authentication mechanism for the policy-copy gate. Candidate publication,
tag movement, and an image labelled secure are not substitutes for the blocked
live installation and hardware gates.

Skopeo inspections use `--authfile`, root policy copy uses source-only
`--src-authfile`, and promotion uses source and destination auth files. Pinned
Cosign has no registry-config flag; its command receives only the config
directory through `DOCKER_CONFIG`. For that reason the auth file that
`verify-published-image.sh` and `promote-published-image.sh` receive must be a
regular file named exactly `config.json`; both refuse any other name. Version-tag resolution must equal the pushed
digest before policy copy.

## Fresh Installation

This procedure describes acceptance criteria, not an installer command. Firn
owns the privileged installation action and consumes the image's schema-1
`/usr/lib/snosi/bootc-secure.json` contract directly.

Before that action, require all of the following:

1. A current, verified Firn installer ISO.
2. An accepted immutable `ghcr.io/frostyard/<profile>@sha256:...` reference and
   a separate tracking tag in the same repository.
3. Public MOK and PCR identities that byte-match the selected image.
4. A blank target of at least 30 GiB and an externally held mode-0600 recovery
   file.
5. UEFI Secure Boot and TPM 2.0 hardware.

The external installer must refuse before writes if capability, OCI signature,
hardware, disk, or public-identity checks fail. It must prove pre-enrollment
shim rejection, enroll the MOK with MokManager in the same firmware state, and
then prove an unattended TPM boot. It creates one 1 GiB ESP and a DPS LUKS2/Btrfs
root opened exactly as `/dev/mapper/root`; it must not add machine-specific root
or LUKS kernel arguments.

After completion, use only public or non-secret installed-state data for
verification. Confirm the immutable provenance record, Type #2 BLS entry, UKI
hash and composefs identity, public MOK/PCR fingerprints, and one TPM token.
Use Firn's E2E and lab matrix for installation evidence; do not revive the
retired Dakota/Fisherman adapter protocol as a manual substitute.

## Recovery Credential Custody

Create the recovery passphrase externally in a mode-0600 regular file and keep
its only durable copy outside the installed disk, OCI registry, CI artifacts,
and repository. Supply its path only to the authorized external action. Verify
it non-destructively before recovery or TPM changes with `cryptsetup open
--test-passphrase`, then remove any installer-owned temporary copy.

Loss of both TPM authorization and the external recovery passphrase is unrecoverable.

## MOK Restage

MOK restage is an installed-image responsibility. Snosi currently provides no
supported CLI or Firn-native lifecycle lane for it.

Preconditions: authenticate the existing encrypted root with the recovery
credential, retain the same immutable installed deployment and firmware state,
and identify the installed public MOK fingerprint. The external action repeats
only MokManager enrollment staging for that authenticated MOK certificate.
It must not repartition, reinstall, or replace the deployment.

After approval in the same firmware state, verify `mokutil --sb-state`, the
enrolled public certificate fingerprint, and MOK signatures on systemd-boot and
unlock test result as evidence.

## Unlock Prompt At Boot

When the TPM cannot unlock the root, the initrd asks for the passphrase or the
recovery key. The prompt has no time limit. After several failed attempts the
unlock service fails, starts again after 1 second and asks again. systemd
counts more than typed answers as attempts, for example a failed TPM unlock, so
the number of answers in one run varies. The dracut module
`shared/bootc-secure/tree/usr/lib/dracut/modules.d/90snosi-root-unlock/` sets
both, because systemd's defaults (90 seconds for `/dev/gpt-auto-root`, no
restart of the unlock service) end in emergency mode, where the root account
is locked.

The initrd cannot tell a slow answer from a root that never appears. If the
root partition is missing, the start therefore also waits without a limit
instead of entering emergency mode.

An installed system gets this with its next image, because the initrd is part
of the image.

## TPM Unlock Retries At Boot

On Secure Boot hardware, the root TPM unseal often retries 1 to 4 times and
then unlocks. The journal of `systemd-cryptsetup@root.service` shows each
retry as a pair of lines after `Automatically discovered security TPM2 token
unlocks volume.`:

```text
WARNING:esys:src/tss2-esys/api/Esys_Unseal.c:295:Esys_Unseal_Finish() Received TPM Error
ERROR:esys:src/tss2-esys/api/Esys_Unseal.c:98:Esys_Unseal() Esys Finish ErrorCode (0x00000128)
```

`0x128` is `TPM_RC_PCR_CHANGED`: a PCR changed while the policy session was
open. Any PCR counts, not only the signed PCR 11. The cause is the kernel: under
Secure Boot, the IMA arch policy measures each module's first load into PCR 10
while udev loads modules, and on a hardware TPM each unseal attempt takes
about 1 s. No systemd PCR extend lands in the unseal, and no unit order can
hold off a kernel measurement. systemd retries by design, up to 30 times
([#1358](https://github.com/frostyard/snosi/issues/1358)).

snosi-health records these boots as `tpm_unlock` `ok_after_retry`
`PCR_CHANGED`. Under 10 retries the record stays local (`reportable: no` in
`snosi-health --list`); from 10 retries, or on any fallback to the passphrase
or recovery key, it is reportable
([ADR-0043](adr/0043-keep-routine-tpm-unlock-retries-local.md)). Investigate a
host that reaches 10 retries or falls back: `journalctl -b -o short-monotonic
-u 'systemd-cryptsetup@*' -u 'systemd-pcr*'` shows whether a `systemd-pcrextend`
line lands between the token line and the last retry.

## TPM Replacement And Recovery Reenrollment

TPM replacement and reenrollment are installed-image responsibilities. Snosi
currently provides no supported CLI or Firn-native lifecycle lane for them.

### Clear the stale SRK after replacing a TPM

Rotating the LUKS TPM token is not sufficient. systemd separately stores the
SRK public key of the TPM it last saw, and after a **replacement** that stored
key belongs to the old device. `systemd-tpm2-setup` and
`systemd-tpm2-setup-early` then fail on every subsequent boot:

```text
TPM key integrity check failed. Key most likely does not belong to this TPM.
```

The system still boots and still TPM-unlocks — the LUKS token is independent of
this — but it is permanently `degraded`. Remove the stale key so systemd
re-derives it from the new TPM on the next boot:

```bash
# /var on a composefs deployment is state/os/<stateroot>/var. <root>/var also
# exists, is a different directory, and nothing mounts it.
rm -f /var/lib/systemd/tpm2-srk-public-key.pem
```

Offline, with the root mounted at `$m`, that path is
`$m/state/os/<stateroot>/var/lib/systemd/tpm2-srk-public-key.pem`; assert the
stateroot glob matches exactly one existing directory before writing, or the
removal silently does nothing.

This is not required for reenrollment against the **same** TPM, where the
stored key is still correct.

NvPCR is a separate matter and needs no operator action: the secure profiles do
not consume NvPCR attestation, and `systemd-pcrproduct`/`systemd-pcrlogin@` are
masked in the shipped image precisely because their anchor cannot survive a
TPM change or a PCR signing key rotation.

`/dev/mapper/root` remains the opened Btrfs mapper for mounting and runtime; it
is not the LUKS2 device. Before recovery authentication or TPM enrollment,
derive and validate exactly one LUKS2 backing device:

```bash
ROOT_BACKING_DEVICE=$(cryptsetup status root | awk '/^[[:space:]]*device:/{print $2; exit}')
ROOT_BACKING_DEVICE_COUNT=$(cryptsetup status root | awk '/^[[:space:]]*device:/{print $2}' | grep -Ec '^/dev/')
[[ "$ROOT_BACKING_DEVICE_COUNT" -eq 1 ]]
[[ "$ROOT_BACKING_DEVICE" == /dev/* && "$ROOT_BACKING_DEVICE" != *$'\n'* ]]
cryptsetup isLuks "$ROOT_BACKING_DEVICE"
cryptsetup open --test-passphrase --key-file "$RECOVERY_KEY" "$ROOT_BACKING_DEVICE"
```

Preserve the immutable OCI reference, image version, installed UKI hash, and
installed `.pcrpkey` public identity. The authorized action must enroll the
replacement TPM against that installed UKI public key, using this exact command:

```bash
systemd-cryptenroll --unlock-key-file="$RECOVERY_KEY" --tpm2-device=auto --tpm2-pcrs= --tpm2-public-key="$INSTALLED_PCR_PUBLIC_KEY" --tpm2-public-key-pcrs=11 --tpm2-pcrlock= "$ROOT_BACKING_DEVICE"
```

Afterward, record the new token ID, prove the old token is unavailable, repeat
the non-destructive recovery verification against `"$ROOT_BACKING_DEVICE"`, and
prove a distinct unattended boot using the replacement TPM. Do not retain
recovery bytes, TPM state, or writable firmware variables in the evidence
record.

## Startup keyboard

[ADR-0067](adr/0067-use-the-installed-keyboard-at-disk-unlock.md) puts the
US, German and French default layouts inside the signed UKI. A compatible
installer can save one of those layouts for a new encrypted install. An
update does not switch the layout on an existing computer. Older images
still use US. A new image with a missing or unusable layout hint says
**Startup keyboard: US (fallback)**. You may see this message on the splash
screen even when the TPM unlocks the disk without a prompt.

If the prompt names a different layout from the one you expected, type
using the layout shown or use your saved recovery key, if you have one.
Do not use the German combining macron below (Shift+AltGr+the ISO `<` key)
in a disk passphrase: the Linux console map omits that dead key.

A rollback to an earlier UKI also restores that UKI's keyboard behavior.
Keep access to the recovery key (for TPM encryption) or know how to type
the disk passphrase in US before going back to an image that predates
layout support. Do not reenroll the TPM just to switch keyboard layouts.

## ESP Repair

ESP repair is an installed-image responsibility. Snosi currently provides no
general reconstruction CLI or Firn-native lifecycle lane.

The narrow exception is [`snosi-kargs`](snosi-kargs.md), which owns only
`loader/addons/50-snosi-cmdline-local.addon.efi`. It may mount the one ESP beside the
encrypted root when `bootctl` cannot identify an existing writable mount, and
uses verified same-filesystem replacement with restoration on sync failure. It
does not repair or modify shim, MokManager, systemd-boot, UKIs, or BLS metadata.
Bootc persistence of this addon across a deployment update remains `BLOCKED:`
pending a Firn-native Snosi lifecycle lane and authorized secure OCI artifacts.

Preconditions: recovery-authenticate the existing encrypted root; retain the
immutable deployment reference, composefs ID, expected UKI hash, MOK public
certificate, and PCR public identity; and identify the one ESP beside the root
backing partition. A future authorized Snosi action reconstructs only the ESP from the
authenticated deployment and must verify hashes and signatures for Debian shim,
MokManager, MOK-signed systemd-boot, Type #2 UKIs, and BLS metadata.

Post-action verification uses `sbverify --list` for signed PE files, `sha256sum
--check` for recorded hashes, and `bootctl --esp-path=<mounted-esp> --no-pager
status` for the selected Type #2 entry. ESP repair cannot alter deployment state,
`/etc`, `/var`, LUKS metadata, or recovery credentials.

## PCR Signing-Key Rotation

The authorized release process and a future Snosi lifecycle implementation own
the live ceremony. Snosi currently provides no rotation CLI.

1. Generate new RSA-2048, default-exponent PCR material offline; retain only
   the approved public identity in the release workflow.
2. Review public fingerprints and collect old-only baseline boot, token, and
   recovery evidence.
3. Build and validate a dual-PCR transition UKI, then enroll the new TPM token
   from that transition UKI.
4. Publish and prove a new-PCR-only build, including retained rollback boot.
5. Retire the old token only after the rollback proof is complete.

Dual-PCR transition policy is not fallback across independent TPM tokens.
Current CI does not materialize historical production keys or publish transition
artifacts automatically, so the live ceremony remains blocked until authorized
inputs exist.

## MOK Rotation

**External privileged action:** the authorized release and external installer
implementations own MOK rotation. Snosi provides no rotation CLI.

1. Generate an offline RSA-4096 MOK identity and review its public fingerprint.
2. Enroll the new certificate while old trust remains in firmware.
3. Publish new-MOK-signed systemd-boot and UKIs, then prove reconciler behavior
   and boot them under the enrolled trust.
4. Retire every old-signed rollback deployment and prove the complete rollback
   window is gone.
5. Delete old firmware trust and prove old-only content is rejected.

A PE binary does not need dual Authenticode signatures; overlap lives in
enrolled firmware trust. Remove the old MOK only after every old-signed rollback deployment is retired.

## CI Evidence Tiers

| Tier | Proves | Does not prove |
| --- | --- | --- |
| PR mechanics | Secretless build composition and insecure-label mechanics | Signed assembly, registry publication, installation, or Secure Boot |
| Candidate | Protected assembly validation and immutable candidate verification | A successful external install or update |
| Nightly | Secretless fixture-contract regression coverage | Installation, production identities, published artifacts, or hardware coverage |
| Firn E2E/lab | Secure fresh installation and boot for the Firn matrix | Snosi update, recovery, rotation, reconciliation, or Surface hardware behavior |
| Lifecycle | Future Firn-native Snosi evidence across update, rollback, recovery, and transition windows | Representative Surface hardware behavior |
| Hardware | The required representative device's install, input, power, update, rollback, and fallback evidence | Other hardware models or a generalized production claim |
| Legacy mechanics | Existing bootc/nbc behavior and migration mechanics | Conversion to the secure DPS LUKS/MOK/TPM layout |

### Retained update and rotation harnesses

These are test interfaces, not an installer or evidence of a completed
lifecycle run. The retired Dakota adapter no longer produces a state file.
The update harness (`test/bootc-secure-update-test.sh`) reads
`BOOTC_SECURE_INSTALL_STATE`, a mode-`0600` JSON manifest for a stopped,
already installed VM. The rotation harness checks the same path-only state.
The manifest contains paths and public identifiers, never credential bytes:

| key | meaning |
|---|---|
| `schema` | integer `1` |
| `profile` | `floe`, `snow`, or `snowfield` |
| `tracking_ref` | the same-repository tag being followed |
| `accepted_oci_ref` | the immutable `…@sha256:…` reference installed |
| `target_disk` | path to the installed disk image or block device |
| `ovmf_code` / `ovmf_vars` | paths to the firmware the install used |
| `tpm_state` / `tpm_socket` | paths to the swtpm state directory and control socket |
| `recovery_key` | **path** to the recovery credential, never its bytes |
| `mok_cert` / `pcr_public` | paths to the public MOK certificate and PCR public key |
| `ssh_key` | **path** to the harness SSH private key, never its bytes |

Keep the same firmware and TPM state used to install the guest. Do not copy
credential bytes into logs, evidence, or retained state.

#### Update runner protocol

The update harness requires two distinct immutable matching profile references
(`UPDATE_N1_REF`, `UPDATE_N2_REF`) that differ from accepted N, plus matching
`UPDATE_N1_VERSION` and `UPDATE_N2_VERSION` values. Versions use Snosi's exact
14-digit UTC image-version grammar (`^[0-9]{14}$`) and must differ. The harness
requires the running `IMAGE_VERSION` after N+1, N+2, rollback, and return to
match the expected published version; deployment-digest checks remain
cross-transport continuity checks and never compare registry and storage
digests directly. It invokes the external publisher as:

```text
BOOTC_SECURE_UPDATE_PUBLISH_COMMAND --profile "$PROFILE" --tracking-ref "$TRACKING_REF" --slot N+1|N+2 --digest-ref "$REF"
```

The publisher must atomically advance that same tag to the accepted immutable
reference and emit exactly the marker for its supplied slot,
`BOOTC_SECURE_UPDATE_PUBLISH: N+1: published` or
`BOOTC_SECURE_UPDATE_PUBLISH: N+2: published`. A no-op marker is rejected.
The live harness checks that the installed host follows `TRACKING_REF` and
that `oci_ref` in the guest's `/var/lib/snosi/bootc-secure-install.json`
matches the handoff's accepted immutable N reference. Only the retired
Fisherman adapter wrote that guest file. Firn does not write it, so this live
harness stops at the provenance check on a Firn install, even with a valid
handoff manifest. The offline fixtures still run; they do not validate a
Firn install or update.

While the VM is live, external runners may exercise the updater only via the
registry and SSH. They must never open or mutate the target disk, TPM state
directory/socket, or OVMF vars. Strict-policy refusal at pull time is covered
separately by `test/bootc-container-policy-test.sh`.

#### Rotation runner protocol

`test/bootc-secure-rotation-test.sh` is the fixture-tested contract for an
external full-window key-rotation runner. It consumes a Task 9 install-state
manifest and the runner inputs below. The manifest and the recovery credential
it names must both be regular files with mode `0600`; it has the Task 9
path-only schema and must not contain secret-bearing fields. The old,
transition, and new references must be distinct immutable
`ghcr.io/frostyard/<profile>@sha256:<digest>` references for the manifest's
`floe`, `snow`, or `snowfield` profile repository. Old and new public MOK and
PCR identity files must exist.

The harness invokes `BOOTC_SECURE_ROTATION_COMMAND` exactly once for each phase,
in this order, with `--phase` followed by the same `--state`, three reference,
and four public-identity arguments on every invocation:

1. `old-only` establishes the old MOK/PCR baseline.
2. `dual-pcr` proves that the transition UKI unlocks using old authorization,
   then enrolls the new TPM token.
3. `new-pcr` proves new-PCR-only policy while retained rollback still boots.
4. `mok-overlap` enrolls the new MOK while retaining the old certificate until
   all old rollback deployments are retired.
5. `new-mok` boots and reconciles new-MOK-signed content.
6. `old-trust-removed` retires old rollback content before deleting the old
   MOK, rejects old-only content, and proves recovery remains usable.

Each successful phase emits the exact line
`BOOTC_SECURE_ROTATION: <phase>: complete`. Zero exit without that whole line,
or output containing `NOOP` or `no-op`, is rejected. The final phase additionally
emits both `BOOTC_SECURE_ROTATION: old-trust-removed: old-mok-rejected` and
`BOOTC_SECURE_ROTATION: old-trust-removed: recovery-ready`. A nonzero runner
exit is a runner failure, not proof of a security refusal.

Live execution requires explicit transition artifacts and an executable
external runner. Until they exist, missing or invalid requirements print
`BLOCKED: Task 10 bootc rotation proof requires:` and return status `2` before
the harness invokes the runner. Fixture success proves only this runner
protocol, not a completed secure rotation.

### Self-hosted runner trust boundary

Only the manual `snowfield-hardware` job remains on a persistent self-hosted
Actions runner. It is restricted at the job level to `refs/heads/main` and
requires explicit `workflow_dispatch`. `test/bootc-secure-ci-test.sh`
inventories every self-hosted job, fails if one lacks the main-ref guard, and
rejects any reintroduction of the retired Dakota full-window wiring.

The production MOK/PCR signing keys, Cosign key, and R2 credentials remain in
the hosted, protected `native-build` environment and must never be added to a
self-hosted job.

After suspected runner compromise, stop dispatching the hardware job, remove
the runner registration, reimage the host, and restage only reviewed mode-0700
state. A workspace wipe alone is not sufficient incident recovery.

## Existing Installations

Existing bootc and nbc installations cannot be converted in place to this secure layout.

Back up required user data and wait for the fresh-install path to clear its
support gates. Do not use ESP repair, MOK restage, TPM reenrollment, or a
registry tag change as a conversion mechanism.

## Incident Response

| Signal | Immediate response | Required recovery evidence |
| --- | --- | --- |
| Unsigned, wrong-key, or wrong-repository OCI | Stop the install/update, preserve the rejected immutable ref and policy result, and do not weaken policy | Rejection output, immutable digest, policy and public-key fingerprints |
| False or missing capability label | Refuse before writes; do not fall back to an insecure image | Inspected label, digest, and refusal output |
| Wrong-MOK or composefs-mismatched UKI | Stop boot/installation, retain hashes and public fingerprints, and rebuild from an authorized immutable ref | `sbverify` output, UKI hash, composefs comparison, and console evidence |
| ESP full, interrupted finalization, or reconciliation failure | Keep the authenticated deployment intact; use only the external ESP repair action after recovery authentication | ESP free-space/error logs, repaired hashes/signatures, and successful Type #2 boot |
| TPM replacement | Authenticate recovery first, use the external reenrollment action, and prove new-token unattended boot | Recovery test, old-token-unavailable result, new token ID, and new boot ID |
| Lost recovery credential | Stop destructive operations and determine whether current TPM authorization remains available | Custody incident record; if TPM authorization is also lost, record unrecoverable status |
| Suspected MOK/PCR private-key compromise | Stop publication and tag movement, preserve immutable digests and sanitized logs, withdraw unsupported candidates, and rotate through an authorized overlap window | Public fingerprints, replacement build refs, CI URLs, rollback-retirement proof, and revocation results |

Never delete current trust in response to a suspected compromise before a
verified replacement has booted and affected rollback deployments are retired.

## Evidence Retention

For every installation, repair, or rotation, retain public fingerprints,
immutable references and digests, image versions, CI run URLs, console and
runtime evidence, TPM token IDs, and timestamps. Preserve only sanitized logs
and public metadata. Never retain private keys, recovery bytes, MOK passwords,
TPM state, writable firmware variables, or copied installer credentials.
