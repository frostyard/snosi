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
signature, hash contents, registry state, or boot. The lab runs its own gate on
the same bytes at submission and retains the canonical manifest SHA-256 with its
sanitized run record (see [custody of the bytes](#custody-of-the-bytes-and-the-retained-hash)).
The exact, closed schema (no additional keys) is:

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
| `target_ref` | string | yes | Tagged `ghcr.io/frostyard/snow:<tag>` mapping to N+1; tag begins lowercase alphanumeric, then at most 127 lowercase alphanumeric, underscore, dot or hyphen characters; never `latest`, never `version_tag_n`. The mutable `qa-controlled` style tag and the immutable `version_tag_n_plus_1` itself are both accepted (see [intentional differences](#intentional-differences-from-the-lab-gate)) |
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
booted.

### Custody of the bytes and the retained hash

Two independent validators see one manifest. The submitter runs Snosi's
offline preflight locally; it reads at most 16385 bytes, refuses anything over
16384, refuses any shape violation, prints `manifest: valid` and writes nothing.
The submitter then hands the **same bytes** to the lane. The lane does not trust
that local result: its first gate on the manifest is
`python3 /opt/snow-qa/qa.py validate <input.json> <normalized.json>`. It is not
the first step of the workflow — tool availability and the input file write run
before it in `run.sh` — it is the first thing that judges the manifest.

That command parses the submitted bytes, normalizes them, writes the canonical
form to `normalized.json`, and prints the SHA-256 of the **canonical form**, not
of the submitted bytes. Canonical here is the lab's `canonical()`: JSON with
sorted keys, `,`/`:` separators, ASCII escapes and a trailing newline. `run.sh`
persists that printed value as `manifest-sha256.txt`, and `preflight` writes
`manifest_sha256` into `preflight.json`. Those are two independent computations
of the same expression, `sha(canonical(m))`, in two different stages — not one
value copied from the other — so the two retained files agreeing is a real
cross-check. A hash of the raw input bytes is **not** retained. Two
byte-different submissions with the same canonical form therefore share one
retained hash value.

From `preflight` onward the lane re-reads `normalized.json` with a frozen load
that requires exactly canonical bytes and fails closed with `not_canonical`
otherwise. That is read from the pinned source (`read_json` and
`load(path, frozen=True)` in `qa.py`), not a row the validate-only comparison
reproduces. Snosi's preflight imposes no canonical form at all: any JSON that
satisfies the schema and byte cap is accepted, so a submission need only be
canonically identical to another, never byte-identical.

### How the bytes reach the runner

The lane takes the manifest as the Argo workflow parameter `manifest-json`. The
pinned template
([`run-snow-bootc-lifecycle.yaml`](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/argo/workflow-templates/run-snow-bootc-lifecycle.yaml))
hands that parameter to the runner container verbatim as the environment
variable `MANIFEST_JSON`, and `run.sh` writes the file the gate reads with
`printf '%s' "${MANIFEST_JSON:-}" > "$WORK/input.json"`: no newline is added
and nothing else touches the bytes before `qa.py validate` judges them, so the
bytes the Lab validates are exactly the parameter value.

One transport detail changes the byte count without moving the retained hash,
for documents inside the 16384-byte cap. Shell command substitution strips
every trailing newline from its result, so a parameter value built with
`$(cat manifest.json)` reaches the Lab shorter than the file it came from: the
raw byte count the Lab sees can change while the canonical SHA-256 stays
identical, because trailing newlines are JSON whitespace, the stripped bytes
parse to the same object, and `canonical()` reproduces the same form. The cap
is not exempt: on the synthetic manifest, one appended LF is accepted by both
gates with the canonical hash unchanged, while the same append to bytes already
padded to exactly 16384 crosses the cap and both gates refuse the 16385-byte
result (`qa_failed:input_size` / `manifest: file too large`); stripping that LF
back brings the same bytes under the cap and both accept again, so newline
handling can flip acceptance at the boundary even though it never moves the
hash of a document both gates accept. These LF and shell-substitution results
are offline observations on synthetic input against the pinned Lab validator
(`a8b9c332…`); the checked-in comparison fixture tests the byte cap with space
padding and does not exercise LF or shell substitution. A leading UTF-8 byte
order mark is accepted on the Lab side alone: the pinned gate strips it and
retains the same canonical hash, while Snosi's preflight refuses the marked
bytes outright (see the [recorded
comparison](#recorded-comparison-against-the-pinned-material)), so a manifest
that passed the preflight required before submission never carries one into
the lane.

### Where `/opt/snow-qa/qa.py` comes from

The validator material is not a file in the lab checkout. It is the `data:` of
the Argo `ConfigMap` `snow-bootc-lifecycle-scripts`, committed as
[`argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml`](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml).
The workflow template
[`run-snow-bootc-lifecycle.yaml`](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/argo/workflow-templates/run-snow-bootc-lifecycle.yaml)
mounts that ConfigMap read-only at `/opt/snow-qa` and runs `run.sh`, which is
another key of the same ConfigMap; `qa.py` is a third. Nothing else supplies
those paths. The lab's own operator preflight
(`scripts/snow-lifecycle-preflight/run.sh`) extracts `qa.py` from that YAML with
the same regex used for the [recorded comparison](#recorded-comparison-against-the-pinned-material),
so the gate that runs against the committed YAML is the gate the lane runs. Synthetic examples in `test/bootc-secure-lab-manifest-test.py` are
**not** authorized lab identities. The earlier Snosi-only shape (`schema`,
`family: bootc`, `installer_iso_url`, `installer_iso_sha256`) is retired: the
live lane never accepted it, and no supported caller uses it.

## Rules

1. **Preflight and custody:** the submitter MUST run Snosi's offline validator
   on the unchanged manifest before VM creation; a failure stops the run. The
   lab MUST re-run its own `qa.py validate` on the submitted bytes before VM
   creation; a failure stops the run. It MUST compute and retain the SHA-256 of
   the lab's canonical form of the manifest (not the SHA-256 of the submitted
   bytes, and not only the submitter's local result) with the sanitized run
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
| Sanitized manual run record | Exact canonical manifest SHA-256 (never a raw input-byte hash) plus redacted public artifact, registry, stage, boot, rollback and persistence observations (no credentials or firmware/TPM state) |
| CI fixture | `python3 test/bootc-secure-lab-manifest-test.py` checks the validator shape, the fixture, and this spec's key lab obligations only; it does not run a VM or the lab. Its optional pinned comparison runs only when `SNOSI_LAB_CHECKOUT` names a lab checkout at the pinned commit |

## Intentional differences from the lab gate

Both validators pin the same `normalize()` field set, the same 16384-byte cap,
the same timeouts, the same tag forms and the same `target_ref` exclusions. They
differ on purpose in the places below; a run must not force agreement there.
The table records the known deliberate policy differences. The two gates'
handling of a leading UTF-8 byte order mark is a further observed difference,
but it is incidental parser behavior rather than policy, so it is recorded with
its evidence in the [recorded
comparison](#recorded-comparison-against-the-pinned-material) instead of here;
a run must not read the lab's acceptance there as permission to submit a marked
manifest.

| Aspect | Snosi preflight | Pinned lab gate at `a8b9c33` | Why it differs |
| --- | --- | --- | --- |
| Calendar dates | `datetime.strptime(value, "%Y%m%d%H%M%S")` round-trip, so `20260230010101` is refused | `re.fullmatch(r"[0-9]{14}")` only, so `20260230010101` is accepted as a shape | Snosi is stricter on purpose: a non-existent UTC date can never name a published ISO or image, so the handoff refuses it before the lab spends a VM on it. The lab's looser check is not a licence to submit one |
| Optional probe manifests | refused as an unexpected field | accepted: `sysext_probe`, `first_login_probe`, `problems_probe`, `report_probe` | Those are separate lab probes with their own phases and rules. This spec is the standard Snow lifecycle handoff only, so a probe manifest is out of scope here, not invalid there |
| Non-Snow products | refused: `product` must be `snow` | accepted for `floe`, `snowfield` and `sundog` | This handoff is Snow-only; the lane stays product-general |
| Canonical form | not required | required from `preflight` onward (`not_canonical`) | The lab freezes the normalized file between phases; Snosi only checks shape, so it accepts any JSON that satisfies the schema and byte cap |
| Version order | `version_n` strictly earlier than `version_n_plus_1` | strictly earlier for the standard handoff and for a `problems_probe` on its `update` path; only distinct for the probes that never stage, and a sysext suite switch may stage an N+1 with an older timestamp | The standard gate requires ordered versions. A sysext suite switch (trixie N → forky N+1) stages by digest, so the lab admits an older forky N+1; that manifest is a probe manifest this handoff excludes, so the looser rule never applies here |
| Size over the cap | `manifest: file too large` | `qa_failed:input_size` | Same decision, different vocabulary: the lab emits fixed codes, Snosi names the field |
| Error text | names the offending field | fixed code, never the value | Both fail closed without echoing manifest content |

Both accept the same 16384-byte document and both refuse 16385 bytes. Both
accept the `forky-<version>` tag form for `version_tag_n` and
`version_tag_n_plus_1`, chosen independently per side (a trixie N with a forky
N+1 is valid on both), and both accept the immutable N+1 version tag as
`target_ref`.

## Recorded comparison against the pinned material

The comparison below was run by hand on 2026-12-03 against the pinned lab object
and Snosi's own validator; it is a recorded audit, not a CI step, because Snosi
CI cannot reach the lab repository. Reproduce it from the Snosi repository root:

```bash
# Network, once: the clone. The comparison itself does no network I/O.
git clone https://github.com/frostyard/lab ../lab

SNOSI_LAB_CHECKOUT=../lab python3 test/bootc-secure-lab-manifest-test.py -k lab_gate -v
```

Run the file directly, not as `python3 -m unittest test/…`: the file name is not
an importable module name, so `-m unittest` fails with `ModuleNotFoundError`.
Without `SNOSI_LAB_CHECKOUT` the same test is skipped and the rest of the suite
still runs (`python3 test/bootc-secure-lab-manifest-test.py`).

The test reads the ConfigMap YAML as the immutable blob at `LAB_COMMIT`
(`git -C <checkout> show a8b9c332…:argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml`),
never the checkout's worktree file, so a dirty or locally edited checkout cannot
change what is compared; and a checkout that lacks that object fails the test
instead of skipping it. It extracts `qa.py` with the lab's own regex and runs
`qa.py validate INPUT NORMALIZED` next to Snosi's validator on one fixture set.
Recorded statuses, `lab` first:

| Case | Lab `qa.py validate` | Snosi preflight |
| --- | --- | --- |
| Standard synthetic manifest | accept, hash `b4483a704b30187b4a0990e8b9764cc97b182a95b738e534a568d4f19aa488c3` | `manifest: valid` |
| Forky tags for N and N+1 | accept | accept |
| Trixie N, forky N+1 | accept | accept |
| `target_ref` = `version_tag_n_plus_1` | accept | accept |
| Valid JSON padded to exactly 16384 bytes | accept, same hash as the unpadded form | accept |
| Valid JSON padded to exactly 16385 bytes | `qa_failed:input_size` | `manifest: file too large` |
| `version_n` = `20260230010101`, tags and URL consistent | accept | `version_n: expected valid UTC timestamp` |
| Valid `sysext_probe` manifest | accept | `manifest: unexpected field` |
| `sysext_probe` suite switch: trixie N, forky N+1 with an older version | accept | `manifest: unexpected field` (refused as a probe manifest before any version rule) |
| Standard manifest with the same reverse ordering | `qa_failed:version_order` | `version_n_plus_1: must be later than version_n` |
| Standard manifest with a leading UTF-8 BOM (`EF BB BF`) | accept, same canonical hash as the unmarked form | `manifest: invalid JSON` |

Every row above except the BOM row is asserted by
`test/bootc-secure-lab-manifest-test.py`: the fixture checks both sides' actual
status, rejected rows by their exact status — the lab's fixed code
(`qa_failed:input_size`) and Snosi's exact line (`manifest: file too large`),
not merely a nonzero exit — and does not bend either side to the other. The BOM
row is the one row here the fixture does not assert: it was recorded offline
against the same pinned material while this section was drafted. Its mechanism
is parser behavior, not policy: `qa.py`'s `read_json` hands the raw bytes to
`json.loads`, which detects a leading UTF-8 BOM and strips it, so the marked
bytes parse to the same object and reproduce the canonical hash `b4483a70…`
unchanged, while Snosi decodes strictly as UTF-8 first, so the marker survives
as a character its JSON parser rejects with the exact line
`manifest: invalid JSON`. The preflight required before submission therefore
refuses the marked form before the lane ever sees it.

The canonical/raw distinction is also recorded: for the standard synthetic
manifest the raw `json.dumps` bytes hash to
`dd3f908eea2ff5f8621c62194054656e4981187510e87f5d9fc40ea84605c59b`, while the
lab printed hash is the canonical form's, and the 16384-byte padded copy of the
same object reproduced that canonical hash unchanged.

Note what this does not cover. The comparison runs `validate` only: no
trust-material fetch, no registry resolution, no VM, and no `preflight`, so the
`not_canonical` rule above is stated from the pinned source and is not a row
this command reproduces. The lab owns the live stages and retains their
evidence.

## References

- Live contract: [lab lifecycle lane](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/docs/specs/bootc-lifecycle-lane.md)
  and its [manifest gate](https://github.com/frostyard/lab/blob/a8b9c332acde69f0a51552af45852c6944d9a2cd/argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml).
- Rationale: [ADR-0008](../adr/0008-digest-first-release-latest-is-promotion.md)
  (immutable digest and tag boundary), [ADR-0010](../adr/0010-credential-handoff-paths-not-bytes.md)
  (no secret bytes in handoffs), and [core ADR-0031](https://github.com/frostyard/core/blob/main/docs/adr/0031-retire-dakota-secure-bootc-installer.md)
  (Firn installer ownership).
- Context: [design/testing.md](../design/testing.md) (fixture vs live proof),
  [bootc-secure-operations.md](../bootc-secure-operations.md) (support and evidence status).
