# Spec: Manual Secure Snow Bootc Lab Handoff

This contract governs one disposable, manual, non-release-gating Snow **bootc**
lifecycle run through the downstream lab. Snosi owns the input manifest and an
offline shape validator (`test/bootc-secure-lab-manifest.py`) that mirrors the
lab's manifest gate. The lab's live contract is authoritative: at lab commit
`a8b9c332acde69f0a51552af45852c6944d9a2cd`,
[`docs/specs/bootc-lifecycle-lane.md`](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/docs/specs/bootc-lifecycle-lane.md)
and the `normalize()` function embedded in
[`argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml`](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml)
define the accepted fields. If this spec and that contract disagree, the lab
contract wins. The lab owns artifact authentication, Firn installation, guest
execution, and retained results. This is the **first increment planned**, not
evidence of a completed secure lifecycle run. Without retained live proof, the
result is BLOCKED and update/rollback remain unproven.

## Interface

One UTF-8 JSON object per run, passed **unchanged** to the offline validator
before submitting the lane:
`python3 test/bootc-secure-lab-manifest.py <manifest.json>`. The validator
mirrors the pinned lab `normalize()` shape gate and checks shape only, not
signature, hash contents, registry state, or boot. The lab re-validates the same
bytes at submission and retains their canonical SHA-256 with its sanitized run
record. The exact, closed schema (no additional keys) is:

| Field | Type | Required | Constraints |
| --- | --- | --- | --- |
| `family` | string | yes | Equal to `product`: exactly `snow` (the lab accepts the other bootc products; this handoff is Snow-only) |
| `product` | string | yes | Exactly `snow`; selects `ghcr.io/frostyard/snow` and the Firn catalog entry |
| `iso_url` | string | yes | Exactly `https://repository.frostyard.org/isos/native/v1/snosi-installer_<iso_version>_x86-64.iso`; never `latest` |
| `iso_sha256` | string | yes | 64 lowercase hex characters |
| `iso_version` | string | yes | Valid 14-digit UTC `YYYYMMDDHHMMSS` timestamp matching the URL |
| `image_n` | string | yes | Immutable `ghcr.io/frostyard/snow@sha256:<64 lowercase hex>` for N |
| `version_n` | string | yes | Valid 14-digit UTC OCI image version for N |
| `version_tag_n` | string | yes | `ghcr.io/frostyard/snow:<version_n>` (trixie) or `ghcr.io/frostyard/snow:forky-<version_n>` (forky test image) mapping to `image_n` |
| `image_n_plus_1` | string | yes | Distinct immutable Snow digest reference for N+1 |
| `version_n_plus_1` | string | yes | Valid 14-digit UTC version strictly later than `version_n` |
| `version_tag_n_plus_1` | string | yes | `ghcr.io/frostyard/snow:<version_n_plus_1>` or `:forky-<version_n_plus_1>` mapping to `image_n_plus_1`; N and N+1 choose the form independently |
| `target_ref` | string | yes | Tagged `ghcr.io/frostyard/snow:<tag>` mapping to N+1; tag begins lowercase alphanumeric, then at most 127 lowercase alphanumeric, underscore, dot or hyphen characters; never `latest`, never `version_tag_n` |
| `snosi_commit` | string | yes | Exactly `39cf19887547f83200866e94e5753888706b49fa` |
| `index_key_sha256` | string | yes | 64 lowercase hex characters; SHA-256 of public `shared/native-ab/keys/import-pubring.gpg` at `snosi_commit` |
| `cosign_key_sha256` | string | yes | 64 lowercase hex characters; SHA-256 of public `cosign.pub` at `snosi_commit` |
| `mok_cert_sha256` | string | yes | 64 lowercase hex characters; SHA-256 of public `shared/native-ab/keys/mok-2026.crt` at `snosi_commit` |
| `trust_fingerprint` | string | yes | Exactly `F37282A35CB6BDFEBFC8FE775A2EAC5C8216FD68`, the signed ISO index primary-key fingerprint |
| `secureboot` | boolean | yes | Exactly JSON `true` |
| `encryption` | string | yes | Exactly `tpm2-luks-passphrase` |
| `timeouts` | object | yes | Exactly `iso_boot`, `install`, `installed_boot`, `stage` and `reboot` as integer seconds, each at least 300, with maxima 1800, 7200, 1800, 3600 and 1800 respectively |

The parser caps input at 16384 bytes (the lab's `input_size` limit) and refuses
duplicate, missing, extra, wrong-type or malformed fields. These constraints
describe preflight, not proof that any ref is signed, reachable, or actually
booted. Synthetic examples in `test/bootc-secure-lab-manifest-test.py` are
**not** authorized lab identities. The earlier Snosi-only shape (`schema`,
`family: bootc`, `installer_iso_url`, `installer_iso_sha256`) is retired: the
live lane never accepted it, and no supported caller uses it.

## Rules

1. **Preflight and custody:** the lab MUST run the offline validator on the
   unchanged manifest before VM creation; a failure stops the run. It MUST
   compute and retain the manifest's canonical SHA-256 with the sanitized run
   record. No private key, recovery passphrase, MOK password, TPM state, or
   writable firmware variables may enter the manifest or retained logs. Missing
   verified N, N+1, or channel identity means BLOCKED, not a fixture PASS.
2. **Authenticate inputs independently:** download the exact versioned ISO at
   `iso_url` and verify its bytes against `iso_sha256`
   (and apply Firn's normal ISO trust checks). At `snosi_commit`, hash the
   committed `shared/native-ab/keys/import-pubring.gpg`, `cosign.pub` and
   `shared/native-ab/keys/mok-2026.crt`, and require `index_key_sha256`,
   `cosign_key_sha256` and `mok_cert_sha256` equality; require the signed ISO
   index fingerprint `trust_fingerprint`. Verify **both** immutable OCI refs
   `image_n` and `image_n_plus_1` with Cosign using that committed key, and
   confirm their signed repository/digest identities, secure-capable labels,
   and declared versions match the manifest. Never accept `:mechanics`, a
   mutable tag as either image identity, or a foreign repository. An unsigned
   or wrong-key image fails closed. Retain public verification evidence.
3. **Installer handoff:** the lab-owned Firn recipe MUST use
   `image.ref=image_n`, explicitly `image.target_ref=target_ref`, the pinned
   committed Cosign public key, `tpm2-luks` encryption and MOK mode under
   enforced Secure Boot. The manifest is Snosi-owned input, **not** a Dakota
   handoff or a substitute for Firn's image schema-1 installer contract. Use
   disposable VM disk, firmware and vTPM state; do not mutate a workstation.
   Guest command transport may require a secure SMBIOS/serial probe; SSH or an
   agent is not assumed to be available.
4. **Channel stability:** resolve `target_ref` in the registry to its current
   manifest digest and require exact equality with `image_n_plus_1` **before
   and after** the stage. If the tracking tag drifts or cannot be verified,
   fail closed; the lab MUST NOT rewrite or move the tag. The shipped updater
   pulls `.spec.image.image` with Podman under the shipped strict update policy
   in `/usr` (`/usr/lib/snosi/containers/bootc-policy.json`); it first switches
   to `containers-storage` and compares the staged registry manifest digest to
   its pulled digest. The lab MUST independently record the signed-image check
   and `bootc status --format json` at each boundary rather than treating a
   stager exit code as boot proof.
5. **Live sequence:** install and boot N with Firn, record unique
   `/proc/sys/kernel/random/boot_id`, then run production
   `/usr/libexec/bootc-update-stage` in the guest. Require
   `.status.staged.image.imageDigest` in `bootc status --format json` to equal
   N+1's `image_n_plus_1` registry digest. Reboot to N+1 with a **new** boot
   ID and require fresh-boot `.status.booted.image.imageDigest` equality to
   N+1. Run `bootc rollback`, reboot to N with a third distinct boot ID and
   require `.status.booted.image.imageDigest` equality to `image_n`. Check the
   initial booted digest against N too. Never infer a boot from a staged
   record or a still-running guest process.
6. **Every boot:** require enforced Secure Boot, measured UKI, unattended TPM
   LUKS2 root unlock after enrollment, and the same lab-written markers in
   persistent `/var` and `/etc` (set on N, checked on N+1 and rollback N).
   Retain sanitized console/runtime checks, boot IDs, public trust fingerprints,
   version/digest observations, and independent signed-image verification.
   If any evidence is absent or a check fails, report BLOCKED/unproven; a
   passing parser or Firn fresh-install E2E alone does not prove update or
   rollback. No recovery, key rotation, ESP/bootloader repair, Snowfield
   hardware, or production support claim follows from this first proof.

## Derived artifacts

| Artifact | Derivation |
| --- | --- |
| Sanitized manual run record | Exact manifest SHA-256 plus redacted public artifact, registry, stage, boot, rollback and persistence observations (no credentials or firmware/TPM state) |
| CI fixture | `python3 test/bootc-secure-lab-manifest-test.py` checks the validator shape, the fixture, and this spec's key lab obligations only; it does not run a VM or the lab |

## References

- Live contract: [lab lifecycle lane](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/docs/specs/bootc-lifecycle-lane.md)
  and its [manifest gate](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml).
- Rationale: [ADR-0008](../adr/0008-digest-first-release-latest-is-promotion.md)
  (immutable digest and tag boundary), [ADR-0010](../adr/0010-credential-handoff-paths-not-bytes.md)
  (no secret bytes in handoffs), and [core ADR-0031](https://github.com/frostyard/core/blob/main/docs/adr/0031-retire-dakota-secure-bootc-installer.md)
  (Firn installer ownership).
- Context: [design/testing.md](../design/testing.md) (fixture vs live proof),
  [bootc-secure-operations.md](../bootc-secure-operations.md) (support and evidence status).
