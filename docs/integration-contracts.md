# Frostyard integration contracts

This is the current producer/consumer map for Snosi's bootc OCI images,
sysexts and Firn ISO. Native A/B, nbc, `snosi-install` and
`snosi-firstboot` integrations were removed by
[ADR-0018](adr/0018-remove-native-ab-and-nbc-lanes.md); past wire formats
are recorded in [prototype history](native-ab-prototype-history.md).
Fragility: 🔴 implicit and easy to break; 🟡 partially enforced; 🟢 schema
checked or type-safe. Consult the producer's source and the named tests
before changing an interface.

## Installed tools and boundaries

| Producer | Consumer | Contract |
| --- | --- | --- |
| Frostyard bootc/libostree debs | `shared/packages/bootc/mkosi.conf` in each OCI profile; each suite's pair in `shared/packages/bootc/{trixie,forky}.conf` | The bootc CLI/storage digest implementation must work against the selected Forky systemd family; repeat build-root bwrap checks on version changes. |
| `frostyard-updex` deb | Base sysext `.feature`/`.transfer` registrations and chairlift | Per-component systemd-sysupdate discovery and Updex's CLI/Go SDK schema; keep the component-capable release ahead of clients. |
| `frostyard-updex` deb (`updex system-image-server`, hidden) | `snosi-system-image@.service` in base | One accepted connection on descriptor 3. `Upgrade` runs `/usr/libexec/bootc-update-stage` and reads its last line; `RollBack` selects the next boot under the same lock and requires its own polkit action. See the [Varlink contract](specs/system-image-varlink.md). 🟢 `system-image-server.chroot` fails an image build with `frostyard-updex` below 2.8.0 or without the command. |
| `frostyard-chairlift` deb | Snow/Snowfield and Sundog package sets | Desktop feature UI; the retired native OS firstboot backend does not ship. |
| `frostyard-chairlift` deb (`/usr/bin/chairlift-first-run`, chairlift ADR-0014) | Snow tree autostart entry `/etc/xdg/autostart/org.frostyard.ChairLift.FirstRun.desktop` | `Type=Application`, only the keys `Name`, `GenericName`, `Comment` (and their localized forms), `Exec`, `Icon`, `Terminal=false`, `NoDisplay`, `StartupNotify`, `Categories` and `Version` (no `TryExec`, `OnlyShowIn`, `Hidden` or other launch condition), `Exec=/usr/bin/chairlift-first-run` exactly, and the program executable by every user; the program gates on `${XDG_CONFIG_HOME:-~/.config}/chairlift/first-run.done` or the legacy `snow-first-setup.done`, and `--mark-done` writes both. The deb ships no autostart entry. 🟢 `first-login.finalize` fails Snow/Snowfield without the executable, with another `Exec`, or with zero or two first-login entries ([ADR-0028](adr/0028-first-login-runs-chairlift-first-run.md)). It also requires installed `frostyard-chairlift` at least 0.23.0 for Welcome’s [installed-app detection](https://github.com/frostyard/chairlift/pull/500). |
| Snow tree `/usr/share/snow/first-run/apps.json` | chairlift first run (`first_run_apps_group`, default `apps_path`) | First-setup's shape: category → `[{name, id, active?}]`, `active` defaults to true, ids are valid Flatpak application IDs and unique. Snosi ships no chairlift config. At most 1 MiB. 🟢 `first-login-check.py` (finalize and `test/first-login-trigger-test.sh`) fails the build on every fault chairlift's `LoadApps`/`ParseApps` rejects, and also on a duplicate JSON key or an empty category key; chairlift hides the Apps step on a bad list. |
| Snow tree `/usr/share/snow/bundles/*.Brewfile` | ChairLift Apps → Bundles and `brew bundle --file=PATH` on Snow and Snowfield | ChairLift scans the directory, reads the first-line comment and previews package names; no fixed CLI filename. Homebrew installs the whole file on request. `test/snow-brew-bundles.test.mjs` checks the plain, tap-free catalog format and unique package names ([ADR-0062](adr/0062-ship-small-homebrew-bundles.md)). |
| frostyard/apt-publisher | Snosi APT sandbox (`frostyard.sources`) | Signed `trixie` indexes (components `main` and `image`) under `https://repository.frostyard.org/debian/`, signed with the same `frostyard.gpg` key; a `build` dispatch to Snosi after each publication from a producer that notifies it. |
| repogen | Sysext transfers | Per-component `SHA256SUMS.gpg` and versioned EROFS filenames under `ext/<component>/`. |
| Snosi ISO publisher | Firn download and `workers/native-installer-redirect/` | Signed `isos/native/v1/SHA256SUMS` and detached signature; Worker reads the index and redirects to the named immutable ISO. |

The base no longer installs `frostyard-nbc` or
`nbc-update-download.service` (`test/no-nbc-test.sh`). Only bootc profiles
are built. The public ISO signing ring and MOK/PCR identities remain at
`shared/native-ab/keys/` because Firn, bootc-secure and external lab bootc
lanes use that path; the native-named directory is not an OS update source.

## Updex and sysext discovery

The base ships one `sysupdate.<name>.d/` directory per sysext with
`<name>.feature` and `<name>.transfer`. These download `/usr`-only EROFS
overlays into `/var/lib/extensions.d/` for systemd-sysext; Updex exposes
components and features to chairlift. Keep each component in its
own definitions directory: systemd-sysupdate version-locks enabled transfers
sharing a directory. The source uses `Verify=true` with the Frostyard
repository key installed at both systemd vendor keyring names; the client
verifies `SHA256SUMS.gpg` before trusting hashes. The secure bootc composition
restores that keyring after `systemd-container/forky` overwrites `.pgp`.
`test/sysext-signature-verification-test.sh` guards this trust path statically
and, with `--rootfs`, on every built OCI tree. For the `/usr`-only authoring and service activation
constraints see [sysext design](design/sysexts.md).

Updex `features check --json` and `features update --json` can emit top-level
or nested `null` instead of `[]` for an empty Go nil slice. A consumer's
feature-check parser must accept the terminal `null` as empty; `features list`
is still expected to be an array. Downstream broker maintenance state may
emit `updates:null` and clients must not assume `[]`. Chairlift uses Updex's
Go SDK for its feature read path and is nil-safe; its SDK version must remain
compatible with the installed Updex. Shape changes need coordinated tests
and releases. A future schema-owning update/sysext API is discussed in the
[daemon design](plans/2026-07-20-update-api-daemon-design.md).

## Installed bootc deployment snapshot

`/run/snosi/deployments` is a root-written, world-readable (0644) snapshot,
atomically published. `snosi-deployments.service` fills it in at boot unless
the stager has already done so. The stager replaces it after each successful
`bootc status --format json` read under its update lock, without querying
bootc again. The service is wanted, not required at boot, and the boot
target does not wait for the read or write to finish. Publishing is best
effort and does not determine an update's outcome.

Read it as UTF-8 `key=value` lines; split at the first `=`, take keys by
name, and ignore unrecognized keys. Do not source the file as shell code.
Each of these keys appears once in a complete snapshot:

| Key | Value |
| --- | --- |
| `read_at` | Time of the observation, ISO 8601 with UTC offset. |
| `booted_version`, `booted_digest` | The running deployment's image version and manifest digest. |
| `previous` | `present` for a rollback deployment, `none` when there is no rollback deployment. |
| `previous_version`, `previous_digest` | The rollback deployment's image version and manifest digest. |
| `staged` | `present` for a staged deployment, `none` when there is no staged deployment. |
| `staged_version`, `staged_digest` | The staged deployment's image version and manifest digest. |
| `staged_locked` | `true` for a download-only stage, otherwise `false`. |
| `rollback_queued` | `true` when bootc has queued a rollback, otherwise `false`. |

Version and digest fields come from bootc's `image.version` and
`image.imageDigest`. They are empty for an absent deployment or unavailable
metadata. Versions containing control characters are omitted; digests must
be `sha256:` followed by 64 lowercase hex digits. A `present` deployment
with no version is not the same as `none`.

The record is cleared by reboot. A missing or invalid record means
unknown, not `previous=none`. Ignore it if `booted_version` is missing or
not equal to `IMAGE_VERSION` in `/usr/lib/os-release`. An unobserved change
(e.g. a manual `bootc rollback`) or a failed refresh can leave the last
snapshot stale. It is not live state and adds no update or rollback action.

## Bootc status and update state

`bootc status --format json` is consumed by
`mkosi.images/base/mkosi.extra/usr/libexec/bootc-update-stage`,
`mkosi.images/base/mkosi.extra/usr/bin/snosi-stream` (`spec.image`, the
booted/staged/rollback `imageDigest` values, `downloadOnly` and
`rollbackQueued`, [ADR-0042](adr/0042-switch-the-bootc-stream-with-snosi-stream.md)),
`mkosi.images/base/mkosi.extra/usr/bin/snosi-update-status`, and chairlift.
The updater reads `spec.image` plus booted/staged/rollback digests and
checks the staged `imageDigest` against the Podman-pulled manifest digest.
`bootc switch` to an identical spec can silently no-op, so a successful
command exit is not a stage proof. The stager's strict update policy in `/usr`
(`/usr/lib/snosi/containers/bootc-policy.json`) gates registry pulls to the
signed GHCR product scopes. Bootc imports the verified image from local
`containers-storage`.

Managed pulls, temporary package-list containers, and dangling-image pruning
use `/var/lib/snosi-bootc-transfer/storage`, with run state under
`/run/snosi-bootc-transfer`. Bootc sees the same overlay store only for the
local import. Both callers hold `/run/snosi/update-stage.lock` during the
preflight and transfer. If the stager's read-only registry lookup matches
the booted manifest, it skips the pull without setting or clearing the
marker. This never authorizes staging. Before attempting a pull, write a
durable marker. A successful transfer, a normal pull error, or the managed
pull-stop handler syncs the private filesystem before removing the marker.
The stager also does this when bootc exits normally with a disk-space refusal
at staging, after the signed pull and package-list capture. This preserves
the cache for the next pull without treating the refusal as a successful
stage ([ADR-0086](adr/0086-keep-finished-downloads-after-a-space-refusal.md)).
The units send TERM to the service cgroup and allow 90 seconds to stop
before escalating to KILL; they stop before unmounting `/var/lib`. The
preflight unmounts leftover private mounts and resets a marked store before
another pull. A failed reset stops before pull or stage. The default store
is not repaired or pruned; only the legacy OS tag for the followed or
target product stream is eligible for retirement.
See [ADR-0079](adr/0079-isolate-the-os-download-store.md).

The sole shipped stager writes these records under `/run/snosi/`:

```text
update-check: outcome=current|staged|held-rollback|rollback-queued|failed
              checked_at=<timestamp>, image=<ref>, running_version=<label>, remote_version=<label>
              rollback_version=<label or empty>, staged_version=<label or empty>
              staged_locked=true|false|<empty>, rollback_queued=true|false|<empty>
              error_class=network|registry|signature|disk_space|lock|other   (outcome=failed only)
update-staged: image=<ref>, digest=sha256:<hex>, staged_at=<timestamp>
update-space-failure: <manifest digest or -> <last-success token or ->
```

The stager replaces `update-check` by atomic rename. The four deployment
fields come from one bootc status read: `.status.rollback.image.version`,
`.status.staged.image.version`, `.status.staged.downloadOnly` and
`.status.rollbackQueued`, respectively. A version is empty if absent or
unusable. The flags are `false` when bootc omits them, or empty if status is
unavailable. These are observations from the check, not live state;
`snosi-update-status` shows the previous version from live bootc status.

When recovering from a failed pull, the stager writes `update-staged` only
if the latest readable status shows a staged digest and `downloadOnly: false`.
Otherwise it removes the file.

Before replacing a staged deployment or retrying its unlock, the stager
removes `update-staged`. This leaves no notice of the old deployment if the
run stops between staging and unlocking. If bootc fails to stage a replacement
and the recovery read still shows the previously announced digest with
`downloadOnly: false`, the stager restores its notice. If the replacement
stays locked after a failed unlock, or the recovery read fails, the old
notice is not restored.

`rollback-queued` means bootc has already queued a rollback for the next
boot. The stager does not stage or unlock an update when it sees this state,
and removes `update-staged`. Reboot to apply the rollback unless bootc also
reports an unlocked staged deployment (for example, from a manual upgrade),
which applies instead. `snosi-update-status` reads live bootc state to report
what will boot. The terminal sign-in message (MOTD) reports recorded checks
without querying bootc. Manual operations can make the record stale, so the
message does not say what will happen on restart. When a check found the system
up to date, the message uses the product's `NAME` from `/usr/lib/os-release`.
Running `bootc rollback` again cancels the queued rollback. A concurrent rollback that removes a staged deployment is
not a digest failure, including during unlock. `snosi-health` does not count
this outcome as a failed update
or use it to infer that the running image was rolled back.

On exit zero, the stager's final human-readable line ends in one or more
` [snosi-result=<token>]` tags. These describe the invocation, not the check
record or what will boot. A new deployment that was both downloaded and
unlocked is reported as ` [snosi-result=new] [snosi-result=unlocked]`. If a
queued rollback stops the check after a new download was verified but before
unlock was confirmed, the line ends in ` [snosi-result=new] [snosi-result=going-back]`.
If unlock was also confirmed, `unlocked` appears before `going-back`. A failed
or interrupted invocation emits no result tags. The
[system image service](specs/system-image-varlink.md) passes these tokens on in
its `Upgrade` reply and treats any other last line as a failure: change the
tokens together with updex.

| Token | Meaning |
| --- | --- |
| `new` | This run staged a new deployment and verified it while it was still download-only. This does not mean it can boot. |
| `unlocked` | This run unlocked a verified download-only deployment, new or previously staged, and confirmed it can apply at restart. |
| `nothing-new` | This run neither staged nor unlocked a deployment (already running, already staged unlocked, or no bootc image spec). |
| `held` | The pulled image matches the rollback deployment and was not staged. |
| `going-back` | The stager stopped on a queued rollback. An unlocked stage, if present, still takes precedence for the next boot. |
| `busy` | The stager did not get the lock and did not write a check record. |

The motd hook and desktop notifier consume these files; `snosi-update-status`
uses `update-check` as history. Readers of `update-check` and `update-staged`
take keys by name and ignore keys they do not know. 🟢

On Snow and Snowfield the timer-only dispatcher records a scheduled OS
deferral with a separate presence marker,
`/run/snosi-update-unmetered/bootc-update-stage/deferred`. It clears the
marker when the next scheduled attempt proceeds, even if the subsequent
check fails; reboot clears it as well. This is the last scheduled decision,
not live network or deployment state. A manual update does not clear it.
The MOTD and `snosi-update-status` read the marker; it is not an
`update-check` outcome. Homebrew and feature deferrals are visible only
in the journal. Deferral does not change the Varlink or staged-update notification contracts.
`error_class` ([ADR-0029](adr/0029-snosi-health-records-problems.md)) is the
class of the stderr of the stager's podman and bootc calls, picked by fixed
patterns; it never holds error text. `snosi-health` reads it for
`update_stage_failed`; `test/bootc-container-policy-test.sh` covers each
class.
The staged-update notifier uses the digest only to acknowledge each staged
update once per user. The notice says the system update is ready and applies
at the next restart, without showing the digest.

On Snow and Snowfield, `bootc-update-stage.service` publishes a readable,
atomically replaced `update-space-failure` record for `disk_space` failures.
Direct Varlink invocations do not publish it. Non-space failures leave it
alone. The digest comes from the pre-pull manifest probe or, if unavailable,
the verified pull; it does not authorize an update. The desktop watches for
changes and reads any pending failure at login. It acknowledges the digest
per user after `notify-send` succeeds. An unknown digest (`-`) is not evidence
of a new update.

A completed non-failed check removes the pending record and replaces the token
in `/var/lib/snosi/update-space-success`. Later failure records carry that
token, so they do not match an acknowledgement from before the success, even
if the user was logged out during the successful check. Reboot clears the
pending record under `/run`, not the success token or the acknowledgement in
`$XDG_STATE_HOME/snosi/update-space-failure.ack` (default state directory:
`~/.local/state`). If home state cannot be written, a runtime acknowledgement
can suppress repeat notices until the user runtime directory clears.
`snosi-update-status --pkg-diff` resolves only an identity-matched
write-once package sidecar through
`mkosi.images/base/mkosi.extra/usr/lib/snosi/staged-packages.sh`:

```text
/run/snosi/staged-packages -> staged-packages.sha256-<64hex>
/run/snosi/staged-packages.sha256-<64hex>/identity     # digest=sha256:<hex>
/run/snosi/staged-packages.sha256-<64hex>/packages.txt # staged image bytes
/run/snosi/staged-packages.sha256-<64hex>/whats-new.json # optional staged notes
```

The library still parses `version=<14-digit>` identities as a retained API,
even though no shipped stager publishes one; do not remove the parser as an
incidental native-lane cleanup. A mismatched sidecar is treated as missing
and the CLI warns/skips the diff without masking ordinary update status.
`test/pkg-diff-test.sh` pins parse, identity and atomic symlink publication.

## Snow What's new files

[ADR-0059](adr/0059-keep-local-package-history-and-staged-notes.md) defines
this read-only contract for ChairLift on Snow and Snowfield. It needs no
network access. The root-owned data files are mode `0644`, with the runtime
sidecar and history directories mode `0755`.

| Data | Path | Format |
| --- | --- | --- |
| Running notes | `/usr/share/frostyard/<IMAGE_ID>.whats-new.json` | UTF-8 JSON with `schema_version: 1`, `image_id`, `suite`, `key_packages` (name globs) and `notes`. Each note has `id`, UTC `merged_at`, `suite`, `category` and `text`. See [build and release format](design/ci-cd.md#snow-whats-new). |
| Running packages | `/usr/share/frostyard/<IMAGE_ID>.packages.txt` | Frozen `apt list --installed` text. Skip the `Listing...` header and blank lines. Take the name before the first `/` (keep architecture qualifiers) and the version from the second whitespace field. |
| Waiting packages | `packages.txt` in the directory resolved from `/run/snosi/staged-packages` | Exact bytes of the waiting image's package file, same format as the running packages. |
| Waiting notes | `whats-new.json` in that same resolved directory | Optional, exact bytes of the waiting image's notes JSON. Compare note IDs to the running notes to find notes that come with a restart. |
| Package history | `/var/lib/snosi-package-history/<seq>.<captured_at>.<IMAGE_ID>.<suite>.<IMAGE_VERSION>.packages.txt` | Exact bytes of the package file as of that boot. `seq` is a ten-digit decimal sequence, `captured_at` is UTC `YYYYMMDDTHHMMSSZ`, and `IMAGE_VERSION` is the 14-digit build version. `IMAGE_ID` is `snow` or `snowfield`; `suite` is `trixie` or `forky`. |

For waiting data, resolve the symlink once and read its `identity` and data
files from the same backing directory. Only use a single `digest=sha256:<64hex>`
line that matches the staged image that will apply. Use live bootc status
when available. When it is root-only, the matching digest in
`/run/snosi/update-staged` and flags in `/run/snosi/update-check` are the
stager's last observation, not proof that a manual operation hasn't changed
bootc state. Skip known locked stages, queued rollbacks without an applicable
stage, missing or mismatched identities and absent data. Do not show a stale
sidecar merely because its symlink exists. A stream switch via `snosi-stream`
can acquire waiting data on a subsequent stager run before reboot, not from
the switch command itself. The sidecar disappears at reboot.

The boot service publishes each snapshot by atomic rename. Enumerate only
the named history files and sort by sequence, not by image version or
capture time; the clock may move backwards and a rollback can boot a lower
version. Files may disappear during enumeration as the oldest are pruned.
Use adjacent snapshots for history comparisons and the later capture time
for the day the machine changed. Use the actual running files for the current
image even if history has a gap. Missing files, older images and unknown
JSON schemas all mean data is unavailable, not that there were no changes.

## Core Flatpak sets

🟢 Each bootc image carries its product's core Flatpak set in the OCI label
`org.frostyard.core-flatpaks`; Firn reads it before installing when a
recipe sets `core_flatpaks = true`
([firn ADR-0018](https://github.com/frostyard/firn/blob/main/docs/adr/0018-image-published-core-flatpaks-label.md)).
The value is compact JSON, `{"version":1,"flatpaks":[{"id":…,"name":…}]}`.
Sources are `flatpaks/snow.json` (Snow and Snowfield) and
`flatpaks/sundog.json`; Floe maps to no file and carries no label key.

With core apps enabled, Firn requests Firefox for Snow and Snowfield at
install time. Turning core apps off skips that request. Keep Firefox in the
first-login list so Welcome can still offer it. Welcome 0.23.0 marks
suggestions it finds in the system or user Flatpak installation as already
installed, without an install switch
([ChairLift #500](https://github.com/frostyard/chairlift/pull/500)). Snosi
does not set a browser preference for the user.

`flatpaks/core-flatpaks.py` holds the product mapping, validates the files
(Flatpak application IDs, names, no duplicates, no empty set), prints each
build's label argument, and checks the packaged image before push in every
`buildah-package.sh` lane. `test/core-flatpaks-test.sh` pins the contract.

Installed systems cannot easily read their image's label, so each image
also ships its set at `/usr/share/frostyard/<IMAGE_ID>.core-flatpaks.json`,
a byte copy of its source file beside the core ADR-0003 provenance files.
The org namespace (core ADR-0004) lets other products, such as chairlift,
read it. Snowfield's file carries Snow's set and Floe ships none.
`shared/composition/core-flatpaks.finalize` installs it and
`core-flatpaks.postoutput` fails the build when the output tree's file is
missing, changed or unexpected. Nothing reconciles installed Flatpaks with a
changed set.

`label` refuses to print while any source is invalid, so a build
cannot stamp a label the repository disagrees with. The secure lane checks
the label again on the pushed, signed digest before `latest` is promoted,
and `test/core-flatpaks-test.sh` requires every packaging lane to pass the
label and check it.

The Firn ISO carries no core list: its former
`/usr/share/firn/core-flatpaks.json` fallback gave every product Snow's
set and was retired once the ISO's Firn read the label.
The optional `just firn-flatpak-seed` recipe reads Snow’s set directly. `snow-first-setup` no longer ships
([ADR-0028](adr/0028-first-login-runs-chairlift-first-run.md)) and is
withdrawn from APT ([ADR-0031](adr/0031-first-setup-retired-without-a-soak.md));
its `core.json` defined no set.

## Public repository and ISO signing

frostyard/apt-publisher publishes signed Frostyard APT indexes under
`debian/dists/<codename>/`; Snosi reads the `main` and `image` components of
`trixie`
([core ADR-0055](https://github.com/frostyard/core/blob/main/docs/adr/0055-publish-debian-packages-through-the-apt-publisher.md),
[ADR-0059](https://github.com/frostyard/core/blob/main/docs/adr/0059-publish-image-only-packages-in-a-separate-apt-component.md)).
`image` holds Frostyard image-only builds; it is empty until ADR-0059 step 5
moves `bootc`, `libostree-1-1` and `incus*` into it. Only the build sandbox
(`frostyard.sources`) enables it; installed images carry no Frostyard APT
source.
The legacy `dists/stable/` suite is frozen. Repogen publishes signed sysext
metadata under `ext/<component>/`. Sysext object names follow
`<name>_<version>_<os-version>_<arch>.raw.zst`; feature/transfer discovery
and the GPG trust ring belong to the base image, not the Firn ISO. Bootc OCI
images publish to `ghcr.io/frostyard/` by immutable signed digest before
promoting `latest`.

The retained Firn ISO publisher in `shared/native-ab/publish/` stages an
immutable `snosi-installer_<14-digit>_x86-64.iso` below `isos/native/v1/`,
verifies candidate bytes over the public HTTP origin, then promotes an
OpenPGP-signed checksum index signature-first/manifest-last. The public
`shared/native-ab/keys/import-pubring.gpg` authenticates that index.
`workers/native-installer-redirect/` derives the uncacheable stable URL
from the live index, without an independent version pointer. After the new
index and the redirect verify, the promote job prunes installer ISOs
([ADR-0036](adr/0036-prune-installer-isos-after-promotion.md)): it keeps the
live ISO, the two versions before it and every object younger than 24 hours,
and one run deletes at most 30 objects. A versioned ISO URL stops working
when its version leaves that window, so a consumer links the stable URL.
Every other deletion of published objects is subject to
[ADR-0018's exact-object gate](adr/0018-remove-native-ab-and-nbc-lanes.md).

### Live installer info

`GET https://repository.frostyard.org/isos/native/v1/installer-info.json`
returns `200` JSON with three strings when the live ISO has valid published facts.

| Field | Meaning |
| --- | --- |
| `iso_version` | The 14-digit UTC build version in the live ISO's filename. |
| `firn_version` | The full Debian version of `frostyard-firn` recorded from the ISO's build root. |
| `snosi_commit` | The 40-character Git commit of the snosi build. |

The Worker requires `iso_name` in `installer-info-data.json` to match the
single ISO filename selected by the live `SHA256SUMS`, and requires that
ISO to exist. If the index, ISO, or facts are unavailable, invalid, or
inconsistent, the route returns `503` JSON with `status: "unavailable"` and
a `reason` code instead of any version fields. `GET` and `HEAD` responses
are `no-store`; `HEAD` omits the body.
Missing installer facts do not affect `healthz` or the stable download. The
JSON is a discovery aid, not a substitute for checking the ISO against the
signed index. See [publication](native-ab-publication.md#live-installer-info)
for how the separate facts file is published.

## Problem records (snosi-health)

🟢 `snosi-health` ([ADR-0029](adr/0029-snosi-health-records-problems.md)) is
the system collector of frostyard/core's problem reports (schema
`frostyard.problem/1`,
[core spec](https://github.com/frostyard/core/blob/main/docs/specs/problem-report.md)).
It publishes these files together as 1 recoverable transaction (staged in
`.pending/`, a `COMMIT` marker, then renames; ADR-0029):

| File | Mode | Content |
| --- | --- | --- |
| `/var/lib/snosi-health/problems.json` | 0644 root | Format 1: `format`, `schema`, `generated`, `image` (`id`, `version`), `secure`, `client`, and `problems[]` with `id`, `kind`, `detail`, `week`, `first_seen`, `last_seen`, `occurrences`, `reportable`. `detail` holds only v1 report fields whose value passes its v1 property schema; `reportable` is true only when the envelope validates and the record is not local-only: a `tpm_unlock` with `outcome` `ok_after_retry`, `tpm_rc` `PCR_CHANGED` and fewer than 10 `retries` is never reportable ([ADR-0043](adr/0043-keep-routine-tpm-unlock-retries-local.md)). No journal text, command line, path, username, unit instance, hostname, machine ID or boot ID. At most 200 records, none older than 90 days |
| `/var/lib/snosi-health/details.json` | 0640 root:sudo | Format 1: for each `id`, `kind`, `local` (the detail before sanitizing), `extra` (full unit names, a crash's executable path) and up to 5 journal texts of at most 1024 characters |
| `/var/lib/snosi-health/state.json`, `journal.cursor` | 0600 root | Private collector state: boot slots and the boot-order flag latched by boot ID, the hashes of the last counted inputs, the updex feature keys, and the system-journal cursor |

Consumers: chairlift's Problems page (both files; `details.json` only for
`sudo` members), `snosi-health --list`, and Floe's sender
`snosi-health-report` ([ADR-0030](adr/0030-floe-sends-problem-reports-with-admin-consent.md)),
which builds a report document with a new `report_id` from a reportable
record and posts it (below). A consumer must accept a `null` `image.id`,
`image.version` or `client` (a host that is not a snosi product). The
collector's inputs are other contracts:

- `/run/snosi/update-check` (above), with `error_class`;
- `bootc status --format json`: `.status.booted.image.version`,
  `.status.rollback.image.version` and `.status.rollbackQueued`; the boot
  service's sample of the flag is in `/run/snosi/boot-rollback-queued`;
- `/var/lib/updex/last-run.json`, format 1
  ([updex spec](https://github.com/frostyard/updex/blob/main/docs/specs/last-run-record.md)):
  an absent file or another format is no record; only features of origin
  `image` or `catalog` count; an unknown `outcome` or `error_class` becomes
  `other`;
- the system journal: systemd-coredump entries and the frostyard library's
  entries (`MESSAGE_ID` `8915bdd215c84cbab0c31c05a1a33e7e`, `FROSTYARD_*`
  fields validated by core's spec rule 4), and this boot's
  systemd-cryptsetup and kernel lines. The systemd-cryptsetup texts are
  systemd v262's; the Forky sentinel PR body asks for a recheck.

#### Older system starts

A newer rollback deployment's version is not enough to record
`booted_older_image`: the collector skips the observation when the observed
`.status.rollbackQueued` is `false`. It prefers the boot service's flag and
uses live status if the file is missing. Once sampled, the flag is kept for
this kernel boot ID so a change to the next boot's order does not relabel
the running boot. A missing or unknown bootc flag keeps the version-only
check. `held-rollback` still supplies the legacy `how=manual_rollback` label
on an observation, not evidence of a request. Existing records remain in
history under the usual retention rule. See [ADR-0087](adr/0087-distinguish-older-default-boots.md).

#### Kernel storage and verification records

`integrity_error` summarizes warning-or-worse kernel diagnostics, not a
comparison against the signed image. Its v1 schema is unchanged:

- `fs-verity` and `dm-verity` name the verifier, not the system image.
- EROFS keeps the existing match: a line starting with `erofs:` or
  `erofs ` must contain `corrupt`, `error`, `fail` or `invalid` (case
  insensitive). Matching read diagnostics with `EINTR` (`-4`) or an
  `ERESTART*` code are excluded. As before, `cannot find valid erofs
  superblock`, `unsupported i_format`, `bogus i_mode` and
  `cannot read erofs superblock: -EIO` do not match. The filter does not
  catch all damage and a match does not prove damage. The remaining
  matches and overlayfs digest failures count as `other`; their messages
  do not establish a link to the running system tree. The original
  messages are kept in the private details file.
- The collector does not emit any new `composefs` records today. That v1
  value remains readable for history and is reserved for positively
  attributed system-tree errors, not inferred from a driver name.
- After updating, the next successful collection (hourly or
  `sudo systemctl start snosi-health.service`) removes a legacy single-
  occurrence, single-line `composefs` record if its only saved line is an
  interrupted EROFS read. This works across a reboot. Older aggregates
  without conclusive details age out normally (90 days from last seen).

Both [Trixie backports' Linux 7.3.8](https://sources.debian.org/src/linux/7.3.8-1~bpo13%2B1/)
and [Forky's Linux 7.3.11](https://sources.debian.org/src/linux/7.3.11-1/)
emit `erofs (device <id>): failed to read inode meta block (nid: <n>): <errno>`
(`fs/erofs/inode.c`, `super.c`). For corruption an EROFS message can instead
say `bogus i_mode (<mode>) @ nid <n>` without printing the returned
`-EFSCORRUPTED` (`-EUCLEAN`). Bootc uses composefs-rs to mount the
file-backed EROFS metadata layer detached and pass it by fd to overlayfs.
EROFS logs the lower layer's anonymous major:minor, not the
`composefs:<digest>` root overlay source that mountinfo exposes.
A loop device such as `loop14p1` is not that file-backed layer. The
overlayfs warning `lower file '<name>' has the wrong fs-verity digest`
(`fs/overlayfs/util.c`, returns `-EIO`) names no device. A data or image
file's fs-verity failure can report `fs-verity (<backing device>, inode <n>):
FILE CORRUPTED!` (`fs/verity/init.c`, `verify.c`); that does not identify
which overlay, if any, was reading the file.

`test/snosi-health-test.sh` validates the output against a pinned byte copy
of core's `v1.json` (`test/fixtures/snosi-health/schema/`) with
`test/lib/json_schema_subset.py`.

### Problem reports from Floe

🟢 Only the tree `shared/snosi-report/tree` ships the sender
([ADR-0030](adr/0030-floe-sends-problem-reports-with-admin-consent.md)):
`/usr/libexec/snosi-health-report`, `snosi-health-report.service`,
`snosi-health-report.timer`, `06-snosi-health-report.preset` and the motd hook
`/etc/update-motd.d/87-snosi-health-reporting`. Snow, Snowfield and Sundog
ship no sender: chairlift's Problems page sends their reports. Base's
`snosi-health` dispatches `reporting` and `send` to the sender, and prints
that problem reporting is not part of the image when it is absent.

| File | Mode | Content |
| --- | --- | --- |
| `/etc/snosi-health/reporting.conf` | 0644 root | Written only by `sudo snosi-health reporting on` and `sudo snosi-health reporting off`: 2 comment lines, `enabled=` 0 or 1, `schema=` (consent is for `frostyard.problem/1` only), `decided_at=` (UTC RFC 3339) and `endpoint=` when a valid one was set. Only lines starting with those 4 keys count and the last value wins; `off` never deletes the file. No image ships this path. `/var/lib/snosi-health/.post.lock` carries the decision: a post holds it and re-reads the file, and `reporting on` and `off` take it after writing, so `off` returns only after the post in flight and no later post starts |
| `/var/lib/snosi-health/sent.jsonl` | 0644 root | 1 line for each posted document: `sent_at` (UTC RFC 3339 of that post, read again before each post), `status` (`accepted` or `rejected`), `http_status`, `problem_id` (16 hex, `null` for the count) and the posted `report`. Only a send that posts every report it selected rewrites the file: it drops entries older than 90 days and lines that are not JSON or have no string `sent_at` ([ADR-0032](adr/0032-sent-jsonl-pruning-and-core-file-override.md)); until then a line that is not JSON is skipped by the reader |

HTTP contract with frostyard/problem-intake
([intake API](https://github.com/frostyard/problem-intake/blob/main/docs/specs/intake-api.md)):
`POST` to `https://report.frostyard.org/v1/report` by default (or the
`endpoint=` of the consent file) with `Content-Type: application/json`, no
`User-Agent`, no `Accept`, no redirect followed, 7 seconds between 2 requests,
and curl `-q` as its first argument so no `~/.curlrc` can add a header, follow
a redirect or set a proxy. At most 20 problem reports a day and 1 `count` a
week; a report of kind `crash` is never sent. A run stops with exit 0 and lets
the next run select again when its clock passes midnight, or the end of the
ISO week of its count, before the next post.

| Answer | Sender |
| --- | --- |
| 2xx | record the document as `accepted` |
| 400, 413, 415 | record it as `rejected`; it is never retried |
| 429, 503, another code, a redirect, a curl failure | stop the run, record nothing, exit 0; the next daily run tries again |

`snosi-health --validate` (base, any user, no lock and no state) is the 1
validator of a report document: it reads JSON values from stdin, prints each
valid one as compact JSON, 1 per line, and exits 1 when any is invalid or the
input is not JSON. The sender asks it about every document before a post. 🟢
`test/snosi-health-report-test.sh` (a fake intake on 127.0.0.1, no root, no
image build).
