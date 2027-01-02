# Snosi contributor context

Snosi builds four Debian Trixie bootc OCI products (`snow`, `snowfield`,
`floe`, `sundog`) and `/usr`-only sysexts. Firn offers these four bootc choices
only. Snowfield ships **untested** on representative Surface hardware: its
catalog inclusion gate is waived, not passed. Snow, Floe and
Sundog have VM fresh-install PASS evidence (lab runs
`bootc-only-iso-install-54wr4` and `-fjrk8`, minideb, 2026-10-24/25; the
earlier Sundog `boot:no_report` was a lab-harness race,
[#1123](https://github.com/frostyard/snosi/issues/1123)).
The Firn ISO pins both `frostyard-firn` and `frostyard-firn-gui` to 0.16.0;
the graphical session runs `firn-gui --kiosk` under cage. Keep
`Environment=LP_NUM_THREADS=0` in `firn-gui.service`: llvmpipe workers can
finish after virtio-gpu copies the frame, leaving the display stale. The
GRUB menu boots firn-gui in cage by default ([ADR-0052](docs/adr/0052-start-the-graphical-installer-by-default.md)); the local TUI is still a menu choice and always runs on serial. Only the `s` entry runs Orca and Firn on Xwayland for keyboard
access. It disables Orca key echo and passes `FIRN_SCREEN_READER=1` to Firn
alone to keep password fields masked; the ordinary GUI stays on Wayland
([live installer guidance](shared/firn-installer/README.md#start-with-speech),
[ADR-0022](docs/adr/0022-installer-graphical-and-console-boot-entries.md)).
The ISO ships `lvm2` for explicit, confirmed volume-group release. Keep
LVM auto-activation disabled, `blk-availability.service` masked so it cannot
stop unrelated groups at shutdown, and `mdadm` off the medium.
Native A/B and NBC build/runtime lanes were removed; see
[ADR-0018](docs/adr/0018-remove-native-ab-and-nbc-lanes.md) and
[native prototype history](docs/native-ab-prototype-history.md).

## Build and layout

`make verify` is the credential-free baseline gate and `make ci` is what
`ci.yml` runs (core ADR-0044; see [testing](docs/design/testing.md#make-gate));
Node and ShellCheck come from `mise install`; `make verify` and
`validate.yml` run the same `scripts/shellcheck.sh`, which fails unless
`shellcheck --version` equals the `mise.toml` pin (`test/shellcheck-gate.test.mjs`).
`just` lists targets; `just sysexts`,
`just snow`, `just snowfield`, `just sundog`, `just floe`,
`just test-install` and `just run-qemu` cover local builds and bootc tests.
The Justfile bootstraps mkosi at the commit pinned in
`.github/workflows/build.yml`. The retained
`shared/native-ab/ci/bootstrap-mkosi.sh` bootstraps the installer ISO's
mkosi at that pin, and `check-mkosi-pin.sh` fails when any workflow names a
`systemd/mkosi@` ref other than that pin (`test/check-mkosi-pin-test.sh`);
their directory name is historical.

The root `mkosi.conf` builds base plus sysexts. Each profile resets the
inherited `Dependencies=` list before adding `base`, then includes bootc
packages, `shared/bootc-secure/mkosi.conf`, its product composition/kernel,
and `shared/outformat/image/mkosi.conf`. mkosi list-valued settings accumulate
in `Include=` order: check the resolved summary when rearranging fragments.
The himmelblau APT source is scoped to `shared/himmelblau/sandbox/` and its
sysext builds in a separate mkosi invocation with
`--sandbox-tree=shared/himmelblau/sandbox --incremental=no --cache-only=never`,
in both `just sysexts` and `build.yml` (ADR-0020). `--cache-only=never` forces
the metadata sync (mkosi 57907f58 skips it when the base cache is current) and
mkosi requires `--incremental=no` with it. `test/third-party-apt-source-scope-test.sh` rejects a
new third-party source in `mkosi.sandbox/`. `frostyard.sources` lists
`Components: main image` (core ADR-0059); no image ships a Frostyard APT
source, and `test/frostyard-apt-image-component-test.sh` enforces both.
Only the firn-installer profile may install `frostyard-firn-gui`, which
erases disks; `test/firn-gui-scope-test.sh` rejects it in every other
package list and build script. No image may enable GDM automatic or timed
login, because no image creates the user it would name;
`test/gdm-autologin-scope-test.sh` enforces this.
Snow and Snowfield ship the Debian `gnome-system-monitor` (Flathub has no
GNOME System Monitor). It is no longer a Logo Menu entry, but the old
`/usr/libexec/missioncenter-helper` command still execs it
(`test/system-monitor-launcher-test.sh`). Don't show launchers for missing
programs. The Logo Menu's **All Apps** opens GNOME's app grid. Keep saved
menu settings and legacy schema keys intact.
Snow and Snowfield ship exactly one first-login trigger,
`shared/snow/tree/etc/xdg/autostart/org.frostyard.ChairLift.FirstRun.desktop`
(`Exec=/usr/bin/chairlift-first-run`), and the app list
`usr/share/snow/first-run/apps.json`; Sundog and Floe ship none, and no
build input may name `snow-first-setup` (ADR-0028; its deb is withdrawn
from APT, so a revert needs a republication first, ADR-0031).
`shared/composition/first-login.finalize` and
`test/first-login-trigger-test.sh` enforce this; base's
`/etc/profile.d/snosi-brew.sh` must stay guarded and skip root.
The starter list offers `org.mozilla.thunderbird_esr` instead of the retired
`org.mozilla.Thunderbird` ID. Keep Firefox in both `flatpaks/snow.json` and
`apps.json` so Welcome can offer it when core apps were skipped. Snow and
Snowfield select the newest APT candidate for `frostyard-chairlift`;
`first-login.finalize` requires at least 0.23.0 for Welcome's detection of
installed suggestions ([chairlift#500](https://github.com/frostyard/chairlift/pull/500)).
The first-login trigger test checks the shipped list and package floor, not
ChairLift's installed-app detection.
Snow and Snowfield load optional shell snippets only through the user's
marked startup line. Keep the unprivileged interactive guards and exact
link checks. Optional prompt and ls icons require the matching base snippet
and a verified Nerd Font; the probe must not write font caches or settings.
See the [shell setup contract](docs/specs/shell-setup.md).
On Forky only, Snow and Snowfield ship native Igloo
(`frostyard-igloo-terminal`) and explicitly select `python3-nautilus` to
load its Files provider. Keep the Ptyxis desktop ID and command alias
deployment-owned, not migrated in user settings, so an update and rollback
resolve the same pins and old custom launch commands. Trixie still selects
Ptyxis ([ADR-0056](docs/adr/0056-use-igloo-on-forky-snow.md)).
On both suites, only Snow and Snowfield select `frostyard-nsl` from APT
([ADR-0063](docs/adr/0063-ship-nsl-in-snow-and-snowfield.md)).
Keep the Homebrew handoff user-initiated: do not remove the cask or rewrite
user launchers as part of an image upgrade. Decide KVM and vsock access
separately from package selection.
Snow and Snowfield ship the Snow GTK theme
(`shared/snow/tree/usr/share/themes/Snow/`, ADR-0034), whose colours are
only core's design tokens (sha256-pinned copy
`test/fixtures/frostyard-design/colors.css`). Keep the shared
`libadwaita/gtk.css` import target comment-only and ship no GTK 4 skel
stylesheet on trixie (ADR-0048). Forky alone overlays that target with the
normal-contrast dark palette and seeds its one-line import in skel
(ADR-0068). Leave the accent to libadwaita and never rewrite a user's CSS
(`test/snow-gtk-theme-test.py`). On trixie only, `snow-gtk-style.service`
selects the `Snow-light` theme while the style is light, for GTK 4 apps without
libadwaita. It must write only to its volatile dconf database, by its bus name and not
through a dconf profile, never to a user's settings; that database stays last in
`/etc/dconf/profile/user` (ADR-0049). The default day/night
wallpaper (`usr/share/backgrounds/snow/snow-{l,d}.svg`) is generated by
`artwork/wallpaper/generate_snow_wallpaper.py` from the hero ridge geometry;
regenerate it, never hand-edit it.
No image may give the gnome-remote-desktop daemons TPM access (no `tss` group):
48.1 seals credentials in saved TPM contexts that a reboot invalidates;
`test/grd-no-tpm-access-test.sh` enforces this.
Ship a file that replaces a dpkg conffile through `ExtraTrees=`, never
`SkeletonTrees=`: dpkg prompts on the pre-existing conffile and the build
fails at EOF on mkosi's non-interactive stdin.
The image script phases are BuildScripts, PostInstallationScripts,
FinalizeScripts and PostOutputScripts. Consult
[build pipeline](docs/design/build-pipeline.md) for the detailed composition.

`/usr` is immutable, `/etc` is deployment-managed and `/var` persists.
Sysexts overlay `/usr` only: relocate package `/opt` payloads into `/usr` and
capture only tmpfiles-referenced factory `/etc` values. Shipped runtime units
must not delete `/etc` paths or self-disable: use a `/var` run-once marker;
`check-runtime-etc-guard.sh` enforces this. No tracked tree may hold a path
at or under `usr/lib/user-tmpfiles.d`: `systemd-tmpfiles --user` never reads
it; user rules go in `usr/share/user-tmpfiles.d/` (tmpfiles.d(5)). No tracked
`user-tmpfiles.d` rule may name `.config/containers`: a per-user container
policy hides `/etc/containers/policy.json`. `check-user-tmpfiles-guard.sh`
checks tracked paths and rule contents, not build output or package files
([#1265](https://github.com/frostyard/snosi/issues/1265)). Do not ship `RequiredBy=` or
`.requires/` enablement (`check-required-by-guard.sh`). Do not uphold a
condition-gated unit (`check-upholds-guard.sh`; for sysext deltas
`shared/sysext/finalize/sysext-upholds-guard.sh`).
A sysext that ships a system unit must ship `extension-release.<name>` with
`EXTENSION_RELOAD_MANAGER=1`, or `updex features enable --now` starts nothing
until a reboot (`shared/sysext/finalize/sysext-reload-manager-guard.sh`, ADR-0026).
Never name a daemon in `EXTENSION_RESTART_UNITS=`: systemd-sysext restarts it on
every live updex refresh (updex forces it with `--always-refresh=yes`), starts it
when it is stopped, and waits for it in the boot merge.
The incus sysext names a `DefaultDependencies=no` oneshot that restarts only
`incus.service`, only when incusd changed (`test/incus-restart-if-changed-test.sh`,
ADR-0047).
`test/sysext-authoring-contract-test.sh` also rejects a sysext `mkosi.extra/`
file at a path base ships: mkosi drops it from the delta (#1111).
Base owns the host VM runtime (`qemu-system-x86`, `qemu-utils`, `ovmf`);
every sysext runs `shared/sysext/finalize/sysext-no-base-owned.sh`, which
fails a delta that ships any glob in `shared/sysext/base-owned-paths.txt`.
It also rejects a non-directory copy of any path in the sysext's base tree.
mkosi 00c7f0bc8 keeps the files of every reinstalled `Packages=` entry for
an `Overlay=yes` image, so a sysext must list only packages that its base
tree (`base` or `gui-base`) does not ship.
Every base-built sysext also runs
`shared/sysext/finalize/sysext-strip-product-mesa.sh`, which removes the Mesa
runtime listed in `shared/sysext/product-mesa-paths.txt` from the delta,
because every product pins its own Mesa runtime in its kernel fragment
(trixie-backports on trixie; #1318).
A gui-base-built sysext must not run it: its divergent-lib tripwire must
still see Mesa if gui-base loses it.
Incus uses its bundled `/usr/incus` qemu, not Debian's.
The Frostyard repository key must be the content of
`/usr/lib/systemd/import-pubring.pgp`: `systemd-container/forky` overwrites
the base copy, so `shared/bootc-secure/mkosi.conf` restores it. Build-time enablement
is normalized into `/usr/share/snosi/enablement-manifest.txt`; presets
recreate links on true first boot (`/etc/machine-id` is `uninitialized`).
On updates, `preset-reconcile` directly targets only unhandled unit names per
scope; `Also=` can still enable known units. It records handled names
separately from the last manifest so failed presets can be retried without
replaying successful ones. Keep both with the links under deployment-local
`/etc` so upgrades carry them forward together and bootc rollback selects
an older copy of both.
`base`, `gui-base` and the main image set `PresetVendor=no`
(`test/preset-vendor-pin-test.sh`) to keep build-time enablement in `/etc`.
Every remote `uses:` in `.github/workflows/` pins a 40-hex commit SHA with a
`# vX.Y.Z` comment, or `# vX.Y` when upstream tags releases with 2 parts
(`ryand56/r2-upload-action`); a major-only `# vN` names a moving tag and is
refused. The dated branch-comment form is only for the untagged repositories
in the test's allow list. Each OWNER/REPO has 1 SHA across all workflows.
Every workflow has exactly one top-level `permissions:` of `{}` or read-only
grants, and every `actions/checkout` step sets `persist-credentials: false`.
`test/workflow-pins-test.py` enforces all of it and runs in `make verify`,
`validate.yml` and `nightly-compliance.yml` (core ADR-0021, ADR-0090, #1274).
`action-pin-tags.yml` runs core's online tag check,
`scripts/check-action-pin-tags.sh` (a byte copy of ADR-0090's script, pinned
by sha256 in `test/workflow-pins-test.py`: copy it again, never edit it), on
pull requests that change a workflow and nightly from
`nightly-compliance.yml`; it needs the network, so it stays out of `make ci`.
A test or guard that checks a pin reads it from the workflow and asserts its
form; it never holds a literal SHA (core ADR-0088), and a self-test takes the
pin it edits from its copy. `check-bootc-publication-guard.sh` checks the
`docker/login-action` and release `actions/checkout` pins this way. The owner
reviews each new commit of every action in the publication workflows
(`build.yml`, `build-images.yml`, `forky-publish.yml`: their jobs hold the
signing, registry and R2 credentials) in its bump pull request (L2,
`risk:high`), reading the upstream diff before the merge.

**Second suite (ADR-0037):** the Debian release is a build input.
Trixie is the default and stays unchanged; `mkosi --release forky` builds the
same composition on forky (all 4 products and the sysexts; `sunshine` is
trixie-only, added by `mkosi.conf.d/trixie.conf`: no upstream forky deb).
mkosi cannot remove a list item, so suite-specific packages and trees live in
files whose only `[Match]` is `Release=trixie` or `Release=forky`
(`mkosi.conf.d/`, `mkosi.images/base/mkosi.conf.d/`,
`shared/kernel/{backports,surface}/{trixie,forky}.conf`,
`shared/packages/{bootc,snow}/{trixie,forky}.conf`, `shared/suite/forky/`); a
shared file holds only suite-neutral content.
`test/suite-isolation-test.sh` requires every trixie summary to stay the same
with the forky fragments cut out. `shared/suite/forky/version-id.postinst.chroot`
gives Debian testing `VERSION_ID="14"`. The suite-specific content (bootc
pair and contract, dracut module names, `/var` suite maps) is listed in
[build pipeline](docs/design/build-pipeline.md#suite-specific-content). Forky
base ships a vendor `sockets.target.wants` link for `polkit-agent-helper.socket`
so the first boot after a switch does not wait for preset reconciliation.
The Docker and Tailscale deltas carry iptables on forky only and share the
dev/debdev postinst that resolves build-time `/etc/alternatives` links into
`/usr`. `forky-mechanics.yml` builds forky
Floe, Snow, Snowfield, Sundog and (not on pull requests) the sysexts with no publication; a failed build passes only when every apt error
matches a row of `shared/suite/forky/known-gaps.tsv` (id, log string,
tracking URL), and a passing build fails while a row remains.

## Secure bootc and Forky systemd

**Bootc secure composition (Task 4):** all four OCI profiles include
`shared/bootc-secure/mkosi.conf`, whose isolated, low-priority Forky APT
source supplies a coherent systemd family. The secure image ships schema-1
`/usr/lib/snosi/bootc-secure.json` for Firn and protected UKI assembly.
Protected publication in `.github/workflows/build-images.yml` compares
the supplied MOK certificate and PCR public key against
`shared/native-ab/keys/mok-2026.crt` and
`shared/native-ab/keys/pcr-signing-2026.pub`; bootc-secure and Firn also
consume the public keys. External lab bootc lanes fetch them from snosi main,
so do not rename `shared/native-ab/keys/`. Private keys never enter images:
`shared/security/no-private-keys.finalize` fails any OCI, sysext or installer
ISO build that ships a build-time private key (ADR-0019); the image finalize
removes SSH host keys and ssl-cert's snakeoil pair, and the ISO postinst
removes its SSH host keys. The shared sshd-keygen drop-in checks for a
missing ed25519 host key instead of gating on first boot.
`docs/bootc-secure-operations.md` governs support claims and lifecycle gates;
fixture success does not establish production Secure Boot support.
The sealed UKI command line is `rw composefs=?<digest> lockdown=integrity`
(ADR-0027), plus `splash quiet` when the rootfs ships `usr/sbin/plymouthd`
(Snow, Snowfield, Sundog; ADR-0033). `sealed_cmdline` defines both shapes;
`validate_uki` and `test/bootc-secure-artifact-test.sh` (per product)
enforce them. Never drop
`lockdown=integrity`: linux-surface does not raise lockdown under Secure Boot,
and kargs.d and mkosi `KernelCommandLine=` do not reach a Type #2 UKI.

Forky is a compatibility risk with Frostyard bootc/libostree debs, not a
package-manager guarantee. Repeat that build/root check when either the
Frostyard debs or the selected systemd family changes: build a secure OCI
profile and run `bootc --version` and `bootc container --help` inside a
build-root-only bwrap sandbox, then validate the assembled artifact.
Each suite pins its own pair exactly, in
`shared/packages/bootc/{trixie,forky}.conf` (ADR-0037).
`test/bootc-secure-static-test.sh` checks only the selector values, that the
upstream part of the bootc package version matches
`.assembly.bootc_version` of its suite's contract (the full Debian version
does not equal that field), and that all four profiles consume the fragment. It cannot show that
revalidation happened: do that work when either package or the systemd family
changes. See `docs/bootc-secure-assembly-compatibility.md`.
**Live package-pair check (2026-12-31, both suites):** the Snow lab report
for bootc 1.17.7 / libostree 2026.8 at `11c8954d` records Secure Boot with
test keys: update
via Snow's updater, rollback in both directions, TPM unlock on every test
boot, recovery-key unlock, fresh install and a real Flatpak delta update.
On encrypted test installs `/boot` had an automount with bootc 1.17.7 but not
1.17.5. The update started from an older Snow rebuilt with test keys, not a
published image. The test-key results apply to `11c8954d` only; they do not
cover release-key signing or TPM unlock across a release-signed update.
Separately, the Firn ISO from run `52954758706` installed published
Trixie Snow. See `docs/bootc-secure-assembly-compatibility.md` for the
scope, earlier rootfs and artifact checks, and the release-key gate.
`shared/packages/bootc/finalize/bootc-pair.chroot` checks the bootc version,
hidden command and libostree floor in every OCI build.
bootc 1.17.4 and later copy
`/usr/lib/bootc/install/systemd-boot/loader.conf` at install instead of
writing `timeout 5`, so `shared/bootc-secure/tree` ships it for both suites.
bootc 1.17.3 and later stage global UKI addons with an update and swap them
in at finalize, so `snosi-kargs` mirrors `apply` and `revert` into
`<ESP>/loader/addons.staged`. The 1.17.5 fix for GHSA-9889-q45r-84v7 is in the
initramfs (`initrd-root-fs.target` now requires `bootc-root-setup.service`),
so an installed host gets it only with a new image. See
`docs/bootc-secure-assembly-compatibility.md` for the history.
**Last repeated for the Forky systemd family 2026-11-19 (262-1 to 262.2-1):**
the published Floe `20261118181423` rootfs, moved to exactly the 262.2-1
family with bootc 1.17.3 / libostree 2026.6 unchanged, ran `bootc --version`,
`bootc container --help` and the hidden command's `--help` in a rootfs-only
bwrap sandbox; `bootc-pair.chroot` passed in all four `mechanics-build` jobs
on 262.2-1. The other three rechecks are recorded in
`docs/bootc-secure-assembly-compatibility.md`. Secure assembly on 262.2-1
passed in `build-images.yml` run 44613355607 on main (all four `secure-build`
jobs, validation before the push).

**Issue 517:** Forky moved `gpt-auto-root-luks` udev rules to
`90-image-dissect.rules`, which dracut 106 did not automatically include.
`shared/bootc-secure/tree/usr/lib/dracut/dracut.conf.d/35-gpt-auto-udev-rules.conf`
installs the required rule; `test/bootc-secure-artifact-test.sh` verifies it
inside the UKI. Recheck when dracut or systemd moves the rule.
`shared/bootc-secure/tree/usr/lib/dracut/modules.d/90snosi-root-unlock/`
keeps the initrd's root unlock prompt until it is answered; the same test
checks its two drop-ins inside the UKI.
`shared/bootc-secure/tree/usr/lib/dracut/modules.d/91snosi-unlock-layout/`
adds three startup keyboard maps and names the selected layout on the
human-facing prompts ([ADR-0067](docs/adr/0067-use-the-installed-keyboard-at-disk-unlock.md)).
Keep ESP reads bounded, read-only and out of the TPM unlock dependency
chain. Test with the initrd's tools (Forky uses BusyBox); Debian Plymouth
reads the initrd's `/etc/default/keyboard`, and its dracut console-setup
udev hooks must stay masked there. Build and prove live install, update
and rollback with rebuilt image and installer before marking ready; a
main push automatically publishes the images.
`shared/bootc-secure/finalize/disable-nvpcr.chroot` masks rootfs definitions.
`shared/bootc-secure/tree/usr/lib/dracut/modules.d/90snosi-nvpcr-mask/` masks
the NvPCR definitions that Forky dracut 113 copies into the initrd (#1378).
`test/bootc-secure-artifact-test.sh` checks the initrd masks. Recheck both
sets of masks on Forky updates. The daily sentinel `shared/download/forky-versions.json`
opens a review PR when the source version advances; `test/check-forky-systemd-test.sh`
guards its systemd consumers and four recheck obligations (the fourth,
"snosi-health systemd-cryptsetup text", rechecks the v262 texts that
`snosi-health` parses). Snow/Snowfield's
`wsdd` is one deliberate non-systemd Forky exception (absent from Trixie).
The signed Debian kernel chain is another, scoped to trixie Snow, Floe and
Sundog. The sentinel also tracks `wsdd`; its updates require checking the
Python floor, the Trixie dependency solve, and GVfs discovery. Never select
`wsdd/forky` to promote its Python dependencies.

The secure bootc CLI `snosi-kargs` writes a signed global cmdline addon to
the ESP; arguments are append-only, measured into PCR 12 and excluded from
the signed PCR-11 unlock policy. Use `docs/snosi-kargs.md` for the operator
contract. Snow and Snowfield carry the Snow Plymouth theme from
`shared/snow/tree/usr/share/plymouth/themes/snow/`. The live
`shared/snow/tree/usr/lib/systemd/system/plymouth-start.service.d/10-wait-drm.conf`
waits (bounded) for `/dev/dri/card0` and `/dev/fb0` so Plymouth does not
race DRM discovery or the fbcon handoff. Snow's dracut configuration
copies that same drop-in into the initramfs. The splash arguments come only from the sealed UKI
command line (ADR-0033).

## Updates and publication

Snow and Snowfield start `snow-flatpak-update.timer` from a vendor Wants
link at graphical login, on fresh and upgraded images. Before checking any
settings or updates, require logind to identify the account's display session
as `Class=user` and `Type=wayland` or `x11`. Skip greeters and unknown sessions;
a UID range cannot tell a dynamic greeter from a domain user.
Include libflatpak's default dependency sources so per-user apps can reuse
system-wide runtimes without installing a copy. Keep the service unprivileged
and noninteractive. Do not add a Polkit grant or restore the retired
`bazaar.service`, and never write Bazaar's `auto-update` key. A user's timer mask and explicit
Bazaar off setting win. Before resolving automatic Flatpak updates, use
the base-owned `/usr/libexec/snosi-network-is-metered`, shared with the
system timers: only NetworkManager's yes (1) or
guess-yes (3) defer the check, not a missing or failed query. Manual updates
and core-app seeding do not use this gate. Review changes to sandbox access,
not extra-data payload metadata, in libflatpak's resolved transaction. Hold
updates if the access metadata cannot be compared. A runtime move may
install the new platform and related extensions of the platform or the
moving app. Flatpak resets platform context and bus permissions before
applying the app's permissions, but not USB queries. New platforms with
USB declarations are held. Before downloading content for any new system
runtime or extension, require membership in the `sudo` group, as used by
Debian's Flatpak policy; otherwise leave the move for review in Bazaar.
This does not gate per-user transactions or those that need no new system
runtime or extension. Treat newly unused runtime cleanup as best-effort
while keeping libflatpak's pin protection; do not request removals,
rebases or an already-unused sweep. The local fixture in
`test/snow-flatpak-update-test.py` is not VM evidence (snosi ADR-0073).

Cosign signs and verifies images in the legacy key-signature format: every
`cosign verify` passes `--new-bundle-format=false`, every `cosign sign` passes
that and `--use-signing-config=false`, each with a one-line reason above it, and
the installer ISO's `/usr/bin/cosign` wrapper adds the flag to Firn's `verify`
(`test/cosign-format-test.py`, which downloads the pinned release and needs
the network). Cosign deprecates the flag: do not move past the
v3 series until signing, the bootc policy and Firn work without it.
Each Cosign step fails on a digest that is not `sha256:` and 64 hex digits.
`check-dependencies.yml` proposes stable v3 bumps only with `WORKFLOW_PAT`;
the ISO checksum and all four workflow pins move together. Publish workflow
wiring (which digest reaches a step, whether a step runs) is not tested offline:
the first publish shows it.

On installed bootc systems, `bootc-update-stage.timer` checks for updates.
When it pulls, it uses Podman and the strict update policy in `/usr`
(`/usr/lib/snosi/containers/bootc-policy.json`), which root dotfiles and `/etc`
drift cannot weaken, and stages without forcing a reboot. Snow and Snowfield
route this timer, the two Homebrew timers and `updex-update.timer`
through `snosi-update-unmetered@.service` (ADR-0075). The gate defers
only for NetworkManager's metered yes and guess-yes. Manual commands and
Varlink calls do not use the gate. The stager and `snosi-stream` share the
private overlay transfer profile in `/usr/lib/snosi/containers/` (ADR-0079).
The cache preflight and reset run under the stage lock. Never prune or repair
default Podman storage here; migration is limited to the exact legacy OS tag.
The stager leaves a queued rollback alone and records `rollback-queued`
instead of staging or unlocking an update. It checks the staged digest
and writes `/run/snosi/update-check` and `/run/snosi/update-staged`.
On Snow and Snowfield the background stager also writes
`/run/snosi/update-space-failure` for a disk-space failure. Keep the notice
acknowledgement keyed to the update digest across boots; a successful check
clears the pending record and invalidates acknowledgements via the token in
`/var/lib/snosi/update-space-success`. The MOTD and desktop notifiers consume
the recorded state; `snosi-update-status` reads the check result and live
bootc state.
The stager atomically replaces `update-check` with the observed rollback and
staged versions, stage lock and rollback queue flags. The last output line on
exit zero carries `snosi-result` tags for that run, not a deployment status.
`new` (downloaded) and `unlocked` (may now start) are separate facts; failed
or interrupted runs emit no result tags.
See [the update state contract](docs/integration-contracts.md#bootc-status-and-update-state).
The boot service and stager also write the separate, best-effort
[deployment snapshot](docs/integration-contracts.md#installed-bootc-deployment-snapshot)
under `/run/snosi/`; it is not a live authorization source.

Both suites ship `bootc-finalize-staged.service.d/10-durable.conf` to sync
`/sysroot` at shutdown and flush the ESP if it is mounted at `/boot`. The
hook does not mount the ESP
([ADR-0072](docs/adr/0072-flush-bootc-deployment-writes.md)). The shared
finished-image fragment runs `bootc-finalize-durable.finalize` to check for
the drop-in, the packaged `bootc-finalize-staged-hold.service`, and the
`[Unit]` `Wants=` that pulls it in from `bootc-finalize-staged.service`.
`test/bootc-finalize-durable-guard-test.sh` checks the guard and its wiring,
not live power-loss behavior.

Base also ships the root command
`/usr/bin/snosi-stream`, which moves a machine between the 2 streams of its
own product (`ghcr.io/frostyard/<product>:latest` for trixie, `:forky` for
forky)
([ADR-0042](docs/adr/0042-switch-the-bootc-stream-with-snosi-stream.md)). It
reuses the stager's strict-policy pull, its `/run/snosi/update-stage.lock` and
its locked-and-verified staging, and it runs `bootc rollback` when the target
image is the rollback deployment. `test/snosi-stream-test.sh` drives it with
PATH stubs. The system
`/etc/containers/policy.json` accepts workload images and keeps the four
Frostyard scopes signed: floe, snow, snowfield and sundog.
`--pkg-diff` uses the identity-bound
`mkosi.images/base/mkosi.extra/usr/lib/snosi/staged-packages.sh` sidecar.
That shared library retains `version=` support as an API even though the
only shipped stager publishes a bootc `digest=` identity; do not remove
its version parser without a separate interface decision. The stager keeps
optional Snow notes in the same readable sidecar; their absence or a copy
failure never blocks staging. Snow and Snowfield also start
`snosi-package-history.service` from a vendor wants link on the first boot
of an update. It keeps ten frozen package lists under
`/var/lib/snosi-package-history` ([ADR-0059](docs/adr/0059-keep-local-package-history-and-staged-notes.md),
[reader contract](docs/integration-contracts.md#snow-whats-new-files)).
Base also ships `org.frostyard.SystemImage`, the Varlink interface that lets a
program without root start the stager or select the previous image for the
next boot ([contract](docs/specs/system-image-varlink.md), ADR-0054).
`snosi-system-image.socket` runs `updex system-image-server`; polkit checks
separate actions for `Upgrade` and `RollBack`. Keep the stager's
`[snosi-result=]` tokens in step with updex.
Base enables the packaged `updex-update.timer` on every image through
`mkosi.images/base/mkosi.extra/usr/lib/systemd/system-preset/05-updex.preset`.
It stages sysext revisions with updex, and a staged revision applies at the
next boot. `shared/outformat/image/finalize/updex-timer.finalize` fails the
image build when a preset enables that timer and the unit or its
enablement-manifest entry is missing; the host opt-out is
`systemctl mask updex-update.timer`. The same preset enables
`updex-suite-switch.service` (relinks the running suite's sysexts after a
suite switch, updex ADR-0021), and the same guard checks its unit and the
manifest line `system multi-user.target.wants/updex-suite-switch.service`.
A sysext revision that needs a base
change must set `UPDEX_MIN_IMAGE_VERSION`; see
[docs/design/sysexts.md](docs/design/sysexts.md#automatic-sysext-updates-updex-update-timer).

Base ships the root collector `snosi-health` (bash and jq; ADR-0029) and its
hourly `snosi-health.timer` (`OnBootSec=3min`, idle I/O, no `Before=`, wanted
only by `timers.target`; `06-snosi-health.preset`). It writes
`/var/lib/snosi-health/problems.json` (0644: only fields of core's
`frostyard.problem/1` that pass their v1 schema, never journal text, a path,
a username or a unit instance) and `details.json` (0640 root:sudo) by atomic
rename; `snosi-health --list` prints the problems. On a failed stage
`bootc-update-stage` adds `error_class=` to update-check, never error text.
`shared/outformat/image/finalize/snosi-health-timer.finalize` guards the
preset and manifest entry like `updex-timer.finalize`. systemd-coredump comes
from the Forky family with `Storage=none` and `ProcessSizeMax=1G`
(`shared/bootc-secure/tree/usr/lib/systemd/coredump.conf.d/50-snosi.conf`);
`shared/bootc-secure/finalize/coredump.finalize` also requires `%d` and `%F`
in the core pattern (the CVE-2025-4598 fix), no `fs.suid_dumpable=1`, and
libdw and libelf. Tests: `test/snosi-health-test.sh` (fixtures validated
against a pinned copy of core's `v1.json`),
`test/snosi-health-timer-guard-test.sh`, `test/coredump-guard-test.sh`.
`ProcessSizeMax` gates only the stack text, on the captured core size;
systemd-coredump captures up to the larger of it and the storage limit, and a
host `Storage=external` override must be an `/etc/systemd/coredump.conf.d/`
drop-in that sorts after `50-snosi.conf` (ADR-0032). State no core retention
rule from `ExternalSizeMax`: it compares the stored, possibly compressed size,
and with storage on, the cores of PID 1 and journald stay.

Floe alone ships the problem-report sender: `shared/snosi-report/tree` holds
`/usr/libexec/snosi-health-report`, `snosi-health-report.timer` and the motd
line "Problem reporting is off", and only `shared/composition/floe/mkosi.conf`
adds that tree (Sundog includes `shared/floe/tree`, so the sender has its own).
Reporting is off by default and opt-in: `sudo snosi-health reporting on|off`
writes `enabled=1|0` in `/etc/snosi-health/reporting.conf` and never deletes
that file, and no image ships `/etc/snosi-health`. The daily timer posts at
most 20 reportable problems and 1 weekly count, never a `crash` report, and
`test/snosi-health-report-test.sh` enforces all of it (ADR-0030).

`.github/workflows/build.yml` publishes sysexts; its `build-forky` job
(`needs: build`, so never beside the trixie publish) publishes the forky
`_14_` sysexts to the same `ext/<name>/` and its manifests to
`manifests/forky/`. On a pull request `test-forky` takes its place, beside
`build`. A push or a pull request starts `build.yml` only for a path in its
`paths` list, and it also runs daily: add each new file that a sysext build
reads (`test/sysext-build-inputs-test.py`). Every sysext sets
`CompressLevel=3`; `scripts/recompress-new-sysexts.sh` gives level 19 to the
unpublished ones before the publish (ADR-0066). `build-images.yml` publishes
signed OCI images by immutable digest before promoting `latest`.
`forky-publish.yml` (main only) publishes signed forky test images of Floe,
Snow, Snowfield and Sundog: all 4 on an automatic run (a push that starts
`build-images.yml`, and daily) and 1 on a dispatch (the required `profile` choice
input) (ADR-0050). They go under immutable `forky-<ts>` tags, never `latest`.
Before pushing, the product job reads the current `:forky` config by its
registry digest and checks the source commit. The candidate must descend
from it or have the same commit with a newer version; unreadable state fails
before any registry write. A rerun also needs the current head of main
([ADR-0076](docs/adr/0076-advance-forky-without-waiting-for-main.md)).
After the checks that trixie's `latest` needs, the run moves `:forky`
unless `FORKY_HOLD` has a value (ADR-0051).
`SNOSI_BOOTC_SECURE_SUITE=forky` selects the forky contract (ADR-0038,
ADR-0039). With `promote=true` it builds nothing and moves only `:forky` back
to a `source_tag` digest after its signature and version checks: set the
variable `FORKY_HOLD` of the `native-build` environment first, or the next
eligible run can move it forward, and never delete in GHCR (ADR-0040,
ADR-0051). Writing jobs take turns per product. Fresh automatic runs share
one replaceable pending slot; never cancel a started run: it can leave an
unsigned tag. `nightly-compliance.yml` fails when,
for a product, no run has passed the step that moves `:forky` for 3 days.
The retired server add-ons have no build or base sysupdate wiring; don't add
automatic removal of installed images or state
([ADR-0044](docs/adr/0044-retire-unused-server-sysexts.md) and
[ADR-0053](docs/adr/0053-stop-distributing-the-notesd-sysext.md)).
Published images carry `org.opencontainers.image.version` as both a config
label and a manifest annotation equal to os-release `IMAGE_VERSION`. For
composefs deployments, bootc 1.17.7 prefers config labels and falls back to
the annotation; publication still requires both OCI fields to match.
`build-installer-iso.yml` builds and signed-index-publishes the Firn ISO to
`isos/native/v1/`. `deploy-native-installer-redirect.yml` deploys the
retained `workers/native-installer-redirect/` stable-URL Worker. ISO
publication scripts under `shared/native-ab/publish/` and the public
`shared/native-ab/keys/import-pubring.gpg` remain live despite their names.
The ISO promote job runs `shared/native-ab/publish/retention.sh --execute`
after the index and redirect verify (ADR-0036): it keeps the live
`snosi-installer_*` ISO, the two before it and anything younger than 24
hours, and deletes at most 30 objects a run; a larger backlog deletes
nothing until a maintainer dispatches with `retention_max_delete`
(`test/iso-retention-test.sh`). Every other R2 deletion is gated per exact
object by ADR-0018.

`validate.yml` runs static guards and non-root fixtures, including Firn
catalog/ISO publication, `test/no-nbc-test.sh` and
`test/retirement-plan-test.py`. `nightly-compliance.yml` repeats secretless
policy checks. Secure bootc image-contract and update fixtures do not
substitute for live Firn install, update or rollback evidence. See
[CI/CD](docs/design/ci-cd.md) and [testing](docs/design/testing.md).

## Releases and dependencies

- Tag format: `YYYY-MM-DD.N` (for example `2026-11-22.1`), a GitHub release
  per published Snow image; image tags are `YYYYMMDDhhmmss` timestamps. The
  `native-*` tags are history.
- How a release starts: a push to `main` runs
  `.github/workflows/build-images.yml`; after the images publish, its
  `release` job (`github.event_name == 'push'` only) counts the day's
  releases and runs `shared/bootc-secure/ci/create-github-release.sh` with
  the [Snow notes](changelog.d/README.md) and the package diff from
  `frostyard/changelog-generator`. Snow and Snowfield install the matching
  suite’s notes before packaging on both suites ([ADR-0057](docs/adr/0057-ship-whats-new-with-snow.md)). A `build` repository
  dispatch builds and publishes the images but creates no GitHub release.
- Who tags: that workflow only. Agents never tag, push tags or release.
- Version rule: the build date plus the next free daily counter `N`.
- Internal dependencies:
  - the newest Frostyard APT version at build time, unpinned:
    `frostyard-updex` (`mkosi.images/base/mkosi.conf`; at least 2.8.0, checked by
    `shared/outformat/image/finalize/system-image-server.chroot`), `frostyard-chairlift`
    and `frostyard-intuneme` (`shared/packages/{snow,sundog}/mkosi.conf`).
  - exact Frostyard APT pins: `frostyard-firn` and `frostyard-firn-gui` in
    `shared/firn-installer/mkosi.conf` (`test/firn-installer-iso-test.sh`
    holds the same version); the Frostyard bootc and libostree builds in
    `shared/packages/bootc/{trixie,forky}.conf`, whose move needs the
    revalidation above.
  - commit pins in `shared/download/image-checksums.json`: `hotedge` and
    `logomenu` (frostyard).
  - workflow pins: `frostyard/core` pr-triage (`risk-paths.yml`),
    `frostyard/repogen` publish-to-r2 (`build.yml`) and
    `frostyard/changelog-generator` (`build-images.yml`).
- Who uses this repository: frostyard/firn installs the four products,
  frostyard/lab runs QA on the published images and fetches
  `shared/native-ab/keys/` from `main`.

## Documentation

A Shipped or Superseded plan status must state what landed, checked
against `git log` and `docs/native-ab-prototype-history.md`, not the plan's
checkboxes. The `docs/README.md` plan index must show the plan file's status;
`test/docs-claims.test.mjs` checks that agreement, that every plan has a
`**Status:**` line as the first non-blank line after its H1, whose value
starts with one of Proposed, Planned, In progress, Shipped, Superseded or
Abandoned (optionally followed by " — " and a justification), the ADR
index status markers against each ADR's status, the sysext table against `mkosi.images/`
and the policy scope count.

Keep living design and user guidance current with code. New decisions start
from `docs/adr/TEMPLATE.md`; accepted ADRs are immutable except status and
successor pointers. `docs/README.md` indexes decisions, designs, contracts,
plans and historical records. Use `.memory/README.md` for correction-log
conventions; do not record secrets. `SECURITY.md` names each artifact's own
update path: `bootc-update-stage.timer` for images (next reboot),
`updex-update.timer` for sysexts (next boot) and a new download for the ISO.
A row of core's repository baseline (ADR-0071) is done only when its whole
rule holds, not only its check; a known gap is a follow-up issue, named in
the PR's row table.
`README.md` names no kernel suite: `shared/kernel/backports/mkosi.conf`
requests `linux-image-amd64` for Snow, Floe and Sundog on both suites.
On Trixie, `shared/kernel/backports/trixie.conf` adds the APT policy that
selects the newer eligible kernel from trixie-backports and Forky; on Forky,
APT uses its native candidate. Snowfield has its own linux-surface kernel.
Naming a suite in the README would go stale when that selection moves.
A snosi ADR links another repository's gate or schedule (a lab gate, a soak,
an APT withdrawal) and never states it as snosi's; when a plan changes an
accepted ADR's consequence, a new ADR amends it (ADR-0031).
