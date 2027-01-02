# Build pipeline

Decisions: [ADR-0001](../adr/0001-var-factory-state-outcome-maps.md)
(`/var` inventory), [ADR-0002](../adr/0002-ship-no-enablement-symlinks-in-etc.md)
(presets), [ADR-0004](../adr/0004-sysext-authoring-rules.md) (sysexts),
[ADR-0005](../adr/0005-profiles-as-transport-kernel-selectors.md)
(composition), [ADR-0012](../adr/0012-chunked-layers-cadence-xattrs-chunk-before-seal.md)
(OCI chunking), and [ADR-0018](../adr/0018-remove-native-ab-and-nbc-lanes.md)
(bootc-only output). Removed native mechanisms are recorded in
[prototype history](../native-ab-prototype-history.md).

## Deployment package metadata

The product `package-metadata.finalize` runs after package installation, the
main image finalize and the private-key guard, which reads the real dpkg
`info` directory. It copies the full dpkg database into `/usr/lib/sysimage/dpkg`,
then installs `shared/outformat/image/dpkg.conf` as
`/usr/lib/tmpfiles.d/dpkg.conf`. Installing this rule after the snapshot is
essential: mkosi runs tmpfiles before finalizers, when base and product roots
still need a normal writable database. The shipped config uses `L+` for `status`,
`triggers`, `diversions`, `available` and `arch-native`, and non-replacing `L`
for `info`, targeting the deployment snapshot. `dpkg.conf` owns these paths
and the dpkg directory rules; `apt.conf` must not claim any of them because
it sorts first. The finalizer rejects a second rule for any of those paths.
See [ADR-0021](../adr/0021-query-deployment-package-metadata.md) and its
[`info` migration amendment](../adr/0080-preserve-old-dpkg-file-lists.md).

Before the `/var` audit, the finalizer replaces the factory `/var/lib/dpkg/info`
with the same link as the `L` rule. The vendor wants link for
`systemd-tmpfiles-setup.service` pulls in `snosi-dpkg-info-migrate.service`
before tmpfiles. Its helper skips links and renames any real
`/var/lib/dpkg/info` directory to `/var/lib/dpkg/info.saved.XXXXXXXX/info`
(the randomly named parent is root-only). It leaves existing backups alone
and has no copy-and-delete fallback. The `L` rule does not remove a directory
if the migration fails or is skipped.

The parent `/var/lib/dpkg` remains a real directory. `alternatives/`,
`statoverride`, `lock*`, `updates/` and `parts/` remain real writable state.
Debian's dpkg-query binary and dpkg defaults stay unchanged. apt, PackageKit,
python-apt and scanners reading the standard status path therefore see the
same deployment identity after tmpfiles runs. Administrator alternatives
choices remain writable and persist across updates.

Mutable host package changes remain unsupported. In particular,
`dpkg-divert --add` can replace the `diversions` link with a local file;
the next tmpfiles run restores the link, discarding those local metadata
changes. Rollback between images with snapshots selects the earlier snapshot.
**Rollback to an image without the snapshot leaves dangling links**:
dpkg-query reports no packages and apt lists none until rolling forward.

The frozen `/usr/share/frostyard/<image>.packages.txt` API is unchanged.
Run `python3 test/live/package-metadata.py` after a fresh installation, two
successive image updates, and rollback: it compares package queries and apt
against the frozen inventory and running systemd/bootc versions, and checks
the link layout. For the `info` migration, also capture `dpkg -S` stdout,
stderr and exit status before and after updating from a published image with
a stale real `info` directory. Query a file listed by the new deployment and
check that the old directory's contents and administrator state survive.
Repeat on trixie and forky. On a fresh install, check the link, file lookup
and absence of `info.saved.*`; also check queries after rollback to a previous
image with a snapshot that did not ship the `info` link.
`test/package-metadata-test.py` exercises scratch roots, not live boot ordering.


## Configuration and script phases

The root `mkosi.conf` depends on `base` and all sysexts for `just sysexts`.
Each of the four bootc profiles clears inherited `Dependencies=` before
adding `Dependencies=base`. Profiles include
`shared/packages/bootc/mkosi.conf`, `shared/bootc-secure/mkosi.conf`, their
product composition and kernel fragments, and
`shared/outformat/image/mkosi.conf`. `shared/composition/floe/`,
`shared/composition/snow/` and `shared/composition/sundog/` collect package,
tree and script inputs; Snowfield shares Snow's composition with the Surface
kernel. Include order controls mkosi list-valued settings (`Packages=`,
`FinalizeScripts=`, etc.): confirm a changed order with `mkosi summary`.
`check-profile-dependencies.sh` guards against rebuilding sysexts for every
profile. mkosi's `ToolsTree=default` uses `mkosi.tools.sandbox/`; target APT
settings use `mkosi.sandbox/`. The tools tree enables only mkosi's `misc` and
`runtime` profiles: snosi builds Debian packages with apt and does not need the
optional package-manager profile's `dnf5`, `zypper` and distribution-image
package managers. `ToolsTreePackages=systemd-tpm` still supplies ukify's PCR
signer explicitly. `test/suite-isolation-test.sh` resolves both Trixie and Forky
and rejects a tools-tree selection that restores `dnf5` or drops
`systemd-tpm`. Both sandboxes set APT retries and timeouts and disable HTTP
pipelining (also used by HTTPS) so connection drops can be retried. These
APT settings are build-only and are not copied into images.

For trixie Snow, Floe and Sundog, the kernel sandbox gives Debian's signed
amd64 image and its exact-version base, binary and module dependencies equal
APT priority in trixie-backports and Forky. APT chooses the newer version
after excluding 7.2.11–7.2.15 and 7.3.3–7.3.7 for the btrfs fs-verity defect
([#1130](https://github.com/frostyard/snosi/issues/1130)); Debian lists the
fix in 7.3.8-1. Unversioned `linux-base` can use backports, not Forky.
Firmware and Mesa retain their backports pins. Forky-only versions are blocked outside
the kernel chain and the existing systemd-family and `wsdd` exceptions. The
Forky stream and Snowfield's linux-surface kernel are unchanged.

An incomplete selected chain fails the build.
For a reviewed fallback to the pre-#1544 selector, remove the backports
kernel-chain preference but keep the other pins. In `shared/kernel/backports/`,
remove `linux-image-amd64` from the shared `mkosi.conf`, add
`linux-image-amd64/forky` to `trixie.conf`, and restore the plain
`linux-image-amd64` in `forky.conf`.
Before packaging for publication, `build-images.yml` compares the
built Debian kernel package version with that product's current `:latest`
snapshot. A lower version fails unless the exact product and version pair
are approved in `shared/kernel/backports/allowed-downgrades`. An unreadable
baseline fails even with an exception.

Snow, Snowfield and Sundog install `fprintd` and `libpam-fprintd` for desktop
fingerprint authentication. The shared desktop tmpfiles rule creates
`/var/lib/fprint` with mode 0700; fprintd also declares it as a systemd state
directory. Its D-Bus service starts on demand. Debian's fprintd PAM profile
remains disabled in `common-auth`; enrollment and broader PAM use are optional
([user guidance](../installing.md#fingerprint-readers)).

A file that replaces a package's dpkg conffile (for example
`etc/plymouth/plymouthd.conf`) ships through `ExtraTrees=`, which lands after
dpkg runs. Never ship it through `SkeletonTrees=`: dpkg then finds a
pre-existing conffile, prompts, and the build fails at EOF on mkosi's
non-interactive stdin (`shared/composition/snow/mkosi.conf`).

Image builds have four phases, in order:

1. **BuildScripts:** `shared/scripts/build/brew.chroot` installs Homebrew;
   Snow/Snowfield also run verified Hotedge, Logomenu and Bazaar Companion
   downloads through `shared/snow/scripts/build/`. Build scripts must write
   image content under `$DESTDIR`: mkosi discards the build overlay. For the
   same reason, a build-only tool a script needs goes in `BuildPackages=`
   (for example `jq` in `shared/firn-installer/mkosi.conf`); the script does
   not install it.
   Downloads use `shared/download/verified-download.sh` and pinned SHA-256
   metadata, not unchecked network content. That helper retries 5 times with a
   10-second delay on any curl error, including a connection reset, and it
   never retries a checksum mismatch. Frostyard's `bootc` and
   `libostree-1-1` arrive as debs from the configured APT source, not an
   in-tree source build. Each suite pins that pair to one exact Frostyard
   build in `shared/packages/bootc/{trixie,forky}.conf` (ADR-0037). They are
   revalidated together, because secure assembly depends on both
   ([compatibility contract](../bootc-secure-assembly-compatibility.md)).
2. **PostInstallationScripts:** kernel dracut postinstall, shared
   `shared/scripts/common-postinst.sh`, and the product's setup prepare
   os-release, package inventory and service state. Before dracut, the shared
   `shared/scripts/os-release-links.sh` sets and checks the four public links
   on the rootfs. Forky's dracut copies them into `initrd-release`; Trixie's
   dracut leaves URLs out of that file. UKI assembly embeds the corrected
   rootfs os-release on both suites. The base and installer run the same hook
   in the finalize phase. The kernel postinstall builds the initramfs through
   `shared/kernel/scripts/build-initramfs.sh`:
   dracut 106 can exit 0 with no libc and no dynamic loader in the
   initramfs when its temporary directory is named `dracut.ko*`
   ([dracut-ng 5c53a810](https://github.com/dracut-ng/dracut-ng/commit/5c53a810bbc983efeaec17d88ac06a697059a201),
   fixed in 109), so the helper checks the listing for `libc.so.6` and runs
   dracut again, at most 3 times (`test/kernel-initramfs-retry-test.sh`). Package `/opt` payloads
   destined for immutable images or sysexts must be relocated under `/usr`.
3. **FinalizeScripts:** `shared/outformat/image/finalize/mkosi.finalize.chroot`
   normalizes the image, writes `/etc/machine-id` as `uninitialized`, removes
   SSH host keys and the ssl-cert snakeoil pair, strips `/etc` enablement
   symlinks, records
   `/usr/share/snosi/enablement-manifest.txt` and sets `user.component`
   xattrs for OCI chunking. Presets recreate links on true first boot.
   It also checks the finished os-release links before OCI and UKI packaging.
   On Snow and Snowfield, `shared/snow/finalize/gnome-extensions.chroot`
   runs after schema compilation. It reads the compiled `org.gnome.shell`
   `enabled-extensions` default, including additions from postinstall, and
   gets the Shell major from the image's installed `gnome-shell` package.
   A factory-enabled extension in `/usr/share/gnome-shell/extensions` must
   ship `extension.js` and `metadata.json` with the matching UUID and Shell
   major. The guard names each mismatch and stops the build without changing
   settings or metadata. It also checks the presence and compatibility of the
   opt-in GSConnect extension and rejects it in the factory-enabled list.
   The guard allows one extension to be absent from
   the image: `intuneme extension install` installs it per user under
   `~/.local/share/gnome-shell/extensions/`. This checks compatibility
   declarations, not whether an extension works in a running GNOME session.
   `shared/security/no-private-keys.finalize` then fails the build if any
   build-time private key remains ([ADR-0019](../adr/0019-no-build-time-private-keys-in-images.md));
   sysexts run it on `/usr` and `/opt` through
   `shared/sysext/finalize/sysext-no-private-keys.sh`. Every sysext also runs
   `shared/sysext/finalize/sysext-upholds-guard.sh`, which fails an
   `Upholds=` of a condition-gated unit (delta, then the base tree from
   `$MKOSI_CONFIG`; snosi#1113).
   Every sysext also runs `shared/sysext/finalize/sysext-reload-manager-guard.sh`,
   which fails a delta that ships an entry under `usr/lib/systemd/system`
   without `extension-release.<ImageId>` carrying `EXTENSION_RELOAD_MANAGER=1`,
   so PID 1 loads the units in the same boot (snosi#1189;
   [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)).
   `shared/composition/var-audit.finalize` audits per-product `/var` outcome
   maps and rejects unclassified or stale entries.
   `shared/composition/core-flatpaks.finalize` ships the product's
   [core Flatpak set](../integration-contracts.md#core-flatpak-sets) under
   `/usr/share/frostyard/`.
   `shared/outformat/image/finalize/updex-timer.finalize` fails the build
   when a preset enables `updex-update.timer` or
   `updex-suite-switch.service` and the unit or its enablement-manifest
   entry is missing (see
   [sysexts](sysexts.md#automatic-sysext-updates-updex-update-timer)).
   `shared/outformat/image/finalize/system-image-server.chroot` fails the
   build when `frostyard-updex` is older than 2.8.0 or has no
   `system-image-server` command
   ([ADR-0054](../adr/0054-serve-system-image-updates-over-varlink.md)).
   `shared/outformat/image/finalize/snosi-health-timer.finalize` does the
   same for `snosi-health.timer`, its service and `/usr/bin/snosi-health`,
   for Floe's `snosi-health-report.timer` with its service and
   `/usr/libexec/snosi-health-report`, and it fails a build that ships
   `/etc/snosi-health` ([ADR-0029](../adr/0029-snosi-health-records-problems.md),
   [ADR-0030](../adr/0030-floe-sends-problem-reports-with-admin-consent.md)).
   `shared/outformat/image/finalize/bootc-finalize-durable.finalize` requires
   readable, non-empty regular files, not symlinks, under
   `/usr/lib/systemd/system/` in the finished bootc image: the
   `bootc-finalize-staged.service.d/10-durable.conf` drop-in and the packaged
   `bootc-finalize-staged.service` and `bootc-finalize-staged-hold.service`
   units. It also requires the finalizer to name the hold unit in its
   `[Unit]` `Wants=` list.
   `shared/bootc-secure/finalize/coredump.finalize` (secure composition)
   fails the build unless systemd-coredump ships with `Storage=none`,
   `ProcessSizeMax` at most 1G, `%d` and `%F` in `kernel.core_pattern`, no
   `fs.suid_dumpable=1`, and libdw and libelf.
4. **PostOutputScripts:** `shared/manifest/postoutput/mkosi.postoutput`
   records the image manifest; `shared/composition/core-flatpaks.postoutput`
   fails the build unless the output tree's core Flatpak set matches its
   source; sysext postoutput scripts derive versioned names. `sysextmv.sh`
   and `manifestmv.sh` arrange CI publication output.

The sysext build is two mkosi invocations (`just sysexts`, and the "Build
main and sysexts" plus "Build himmelblau sysext" steps of `build.yml`). The
first builds `base`, `gui-base` and every root `Dependencies=` sysext. The
second runs with `--dependency= --dependency=base --dependency=himmelblau
--sandbox-tree=shared/himmelblau/sandbox --incremental=no --cache-only=never`:
only the himmelblau APT source reaches that sandbox. `--cache-only=never`
forces the repository metadata sync that brings in the himmelblau source; mkosi
57907f58 skips the sync when the incremental base cache is current. mkosi
requires `--incremental=no` with it. Base rebuilds non-incrementally in the
second invocation.
`SandboxTrees=` is universal, so a source in `mkosi.sandbox/` would apply to
every image of every invocation ([ADR-0020](../adr/0020-scope-third-party-apt-sources.md)).
Outputs of both invocations are collected after the second one.

The base includes `pciutils`/`usbutils` and NFS account sysusers definitions
for `_rpc` and `statd`. `test/nfs-system-accounts-test.sh` verifies fresh
and existing account/state handling. Sysext factory `/etc` captures must
match only tmpfiles `C` targets; copying the buildroot's full `/etc` would
publish sensitive base state. See [sysext design](sysexts.md).

### GSConnect

[ADR-0078](../adr/0078-ship-gsconnect-without-background-activation.md) keeps
Debian's GSConnect installed but outside the factory-enabled list on Snow and
Snowfield. `gsconnect-package.chroot` accepts only reviewed Debian payloads:
62-1+deb13u1 on Trixie (GNOME Shell 48) and 74-1 on Forky (GNOME Shell 51).
It verifies the installed checksum manifest and the activation files it uses,
then inserts the opt-in check before the daemon or preferences code runs.
For a Debian update, review the new payload and activation paths on both suites
before updating those checks.

The extension's normal session D-Bus service and Quick Settings preferences
entry go through the guard. Both desktop entries stay hidden. The image
removes the SMS/telephone MIME declarations and their runtime registration
and rebuilds the MIME cache. It drops the Files provider, browser native
messaging host, and extension-list preferences shortcut. It does not install
the optional Debian browser integration package or run upstream's cleanup of
user activation files.

The guard requires the UUID to be enabled and not disabled in Shell settings,
the global extension switch and GSConnect tile to be on, and GNOME Shell to
report the system copy as active before the daemon or preferences can run.
If Shell already reports it active but the guard still sees the previous dconf
values, the guard waits up to ten seconds for all settings to agree. It
opens no listener while waiting and checks Shell again before starting. An
unreadable or inactive Shell state does not grant opt-in. The process exits on
opt-out, if Shell leaves the session,
or if the session bus closes. Shell also reports its unlock-dialog mode via
a read-only endpoint provided by the system extension. An already-running
process can survive Shell temporarily deactivating the extension at lock only
while the upstream `keep-alive-when-locked` preference is on; it must see the
extension return to active after unlock. Lock does not permit a cold start.
This policy gates the
installed service, not executables or activation files already in a user's home.
See [pairing and network behavior](../installing.md#pair-a-phone-on-snow).

## Suite-specific content

The Debian release is a build input
([ADR-0037](../adr/0037-build-forky-as-a-second-suite.md)): `mkosi --release
forky` builds the same composition on forky, and trixie stays the default.
mkosi cannot remove a list item, so content that differs between the suites
lives in files whose only `[Match]` is `Release=trixie` or `Release=forky`.
`test/suite-isolation-test.sh` requires every trixie summary to stay the same
when the forky fragments are cut out. The suite-specific content today:

| Content | Trixie | Forky |
| --- | --- | --- |
| bootc/libostree pair and libgpgme | `shared/packages/bootc/trixie.conf`: 1.17.7 / 2026.8 `~deb13`, `libgpgme11t64` | `shared/packages/bootc/forky.conf`: 1.17.7 / 2026.8 `~deb14`, `libgpgme45` |
| Bootc host tools (`sg`, `newgrp`, `lsmem`, `script`, `renice`, `nmtui`) | `login`, `util-linux`, `bsdutils` and `network-manager` supply the commands | `shared/suite/forky/host-tools.conf` selects `util-linux-extra`, `bsdutils` and `network-manager-tui` in all four bootc products; `host-tools.finalize.chroot` checks the executables in each finished root |
| Avahi stop | Debian's unit is unchanged | `shared/suite/forky/avahi.conf` adds an `avahi-daemon.service` drop-in that clears `ExecStop=` in all four bootc products |
| Secure assembly contract (`/usr/lib/snosi/bootc-secure.json`) | `shared/bootc-secure/tree` | `shared/bootc-secure/suite/forky/tree`, added after the shared tree by `shared/bootc-secure/forky.conf` |
| Isolation pin (forky source, `n=forky` at 50) | `shared/bootc-secure/trixie.conf` adds `shared/bootc-secure/package-manager` | not read: the forky suite sandbox gives the forky source |
| dracut TPM module list (`20-tpm-luks.conf`) | `systemd-pcrphase` (dracut 106) | `systemd-pcrextend` (dracut 112), in `shared/suite/forky/{base,floe,snow}-tree` |
| Product APT backports source and pin (`shared/floe/tree`, `shared/snow/tree`) | `trixie-backports` | `forky-backports`, in `shared/suite/forky/floe-tree` (Floe and Sundog, added last by `shared/suite/forky/floe.conf`) and `shared/suite/forky/snow-tree` (Snow and Snowfield, added last by `shared/suite/forky/snow.conf`) |
| GTK 4 light style (Snow, Snowfield; [ADR-0049](../adr/0049-switch-the-gtk-theme-with-the-desktop-style.md)) | `shared/suite/trixie/snow.conf` adds `shared/suite/trixie/snow-tree` with the `Snow-light` theme, `snow-gtk-style.service` and the dconf `user` profile | `Snow/gtk-4.0/gtk.css` in `shared/suite/forky/snow-tree`: GTK follows the style itself |
| Native libadwaita colours (Snow, Snowfield; [ADR-0068](../adr/0068-restore-snow-blue-in-forky-dark-style.md)) | Shared comment-only `Snow/libadwaita/gtk.css`, no skel import | `shared/suite/forky/snow-tree` replaces the import target with dark, normal-contrast colours and seeds the one-line import in `/etc/skel/.config/gtk-4.0/gtk.css` |
| First-login keyring (Snow, Snowfield; [Debian #1035061](https://bugs.debian.org/1035061)) | `shared/suite/trixie/snow.conf` masks the packaged `gnome-keyring-daemon` user socket and service in `/usr` after dpkg; its user preset disables both names. PAM can start the daemon on password login without a race against these units. Existing `/etc` wants links cannot start the masked units. The GCR, OpenSSH and GnuPG agent units are unchanged. Remove the masks and preset when trixie retires or Debian ships the fix there. | The package includes the upstream fix; no mask or preset override. |
| `/var` outcome map | `var-outcomes.txt` plus `var-outcomes.trixie.txt` | `var-outcomes.txt` plus `var-outcomes.forky.txt` |
| Ghostscript CMap links (`/var/lib/ghostscript/CMap`) | the shared `ghostscript.conf` recreates the Trixie `poppler-data` link set | `shared/suite/forky/base-tree/usr/lib/tmpfiles.d/ghostscript-forky.conf` supplements it with only Forky's additional links; a suite switch preserves `/var` |
| Debian kernel (`linux-image-amd64`, requested by `shared/kernel/backports/mkosi.conf` on both suites) | `shared/kernel/backports/trixie.conf` adds the APT policy that picks the newer eligible kernel from trixie-backports or Forky | APT uses the native Forky candidate |
| Firmware and Mesa for the Debian kernel profiles | `shared/kernel/backports/trixie.conf` pins selected packages to trixie-backports | `shared/kernel/backports/forky.conf` requests the native packages |
| Surface firmware and mesa (Snowfield; the linux-surface packages stay shared) | `shared/kernel/surface/trixie.conf`: `trixie-backports` pins | `shared/kernel/surface/forky.conf`: the same packages from forky, with no suffix |
| Snow and Snowfield packages | `shared/packages/snow/trixie.conf`: `ptyxis`, `libpeas-1.0-0`, `libraw23t64`, and 6 packages that forky does not ship (`libvdpau-va-gl1`, `libxatracker2`, `packagekit-tools`, `vdpau-driver-all`, `xserver-xorg-video-qxl`, `xserver-xorg-video-vmware`) | `shared/packages/snow/forky.conf`: `frostyard-igloo-terminal`, `python3-nautilus`, `libpeas-1.0-1`, `libraw25`; forky's `packagekit` ships `pkgcli` in place of `pkcon`, and no image calls `pkcon` |
| Polkit authentication helper | Polkit 126 has no helper socket unit | Polkit 128's `polkit-agent-helper.socket` is pulled in by a vendor link in `shared/suite/forky/base-tree/usr/lib/systemd/system/sockets.target.wants/` |
| Sysext set | `mkosi.conf.d/trixie.conf` adds `sunshine` to the root `Dependencies=` | no `sunshine`: upstream publishes no forky deb, and the pinned `debiantrixie` deb depends on `libminiupnpc18`, which forky does not ship |
| Sysext publication (`build.yml`) | the `build` job: `_13_` files, `himmelblau` from its scoped invocation (ADR-0020), manifests to `manifests/` | the `build-forky` job (`needs: build`; on a pull request `test-forky` builds and checks the same and uploads nothing): `_14_` files after the name check, no `himmelblau` yet (a known gap), manifests to `manifests/forky/` |
| Host-side contract and tag form (`SNOSI_BOOTC_SECURE_SUITE`, ADR-0038) | unset, empty or `trixie`: the `shared/bootc-secure/tree` contract and `^[0-9]{14}$` tags | `forky`: the forky contract copy and `^forky-[0-9]{14}$` tags; the packager requires rootfs `VERSION_CODENAME=forky`; promotion to `latest` refuses |

`shared/bootc-secure/tree` ships
`/usr/lib/bootc/install/systemd-boot/loader.conf` (`timeout 5`) for both
suites, which bootc 1.17.4 and later copy to the ESP at install.

`test/bootc-secure-static-test.sh` requires the forky contract to equal the
trixie contract except the three bootc version fields.
`test/tss-user-initrd-static-test.sh` requires each forky
`20-tpm-luks.conf` to equal its trixie copy with the one module name changed.
`shared/composition/var-audit.finalize` reads the suite map
`shared/composition/<product>/var-outcomes.$RELEASE.txt` after the product
map when it exists; a path that only one suite ships goes there, and
`test/var-audit-suite-map-test.sh` covers it. The floe, snow (also read by
Snowfield) and sundog maps each have a trixie and a forky suite map: trixie
ships `lib/python/python3.13_installed`, `log/README` and the `wtmp`, `btmp`
and `lastlog` files; forky ships `lib/python/python3.14_installed`.

Forky's `adduser` keeps account history and ID counters under
`/var/lib/adduser`; Trixie's `adduser` has no such state. A switch preserves
Trixie's `/var`, so the state directory from the Forky image build is not
necessarily present on the host. Root's CLI can create it on demand, but
AccountsService's sandbox makes `/var/lib` read-only. The Forky base tmpfiles
rule creates only the state directory, without seeding or replacing its
contents. The Forky drop-in makes only `/var/lib/adduser` additionally
writable; the vendor unit starts after `systemd-tmpfiles-setup.service`.
Trixie needs neither change.

A sysext package list names the real package where a trixie name is a virtual
package: `libasound2t64` and `libcurl3t64-gnutls` (1password, edge). On
trixie each virtual name has only that provider, so the solve is the same; on
forky `libasound2` has 2 providers and `libcurl3-gnutls` has none.

The host-side secure scripts (`assemble-uki.sh`, `buildah-package.sh`,
`ci/push-immutable-image.sh`, `ci/verify-published-image.sh`,
`ci/promote-published-image.sh`, `ci/promote-forky-image.sh`) read the suite from
`SNOSI_BOOTC_SECURE_SUITE` through the helpers of
`shared/bootc-secure/compatibility.sh`
([ADR-0038](../adr/0038-publish-signed-forky-test-images.md)). An unknown
value fails. `.github/workflows/forky-publish.yml` sets it to `forky` for the
1 product that each dispatch selects
([ADR-0039](../adr/0039-publish-forky-test-images-of-every-product.md)); no other
workflow sets it, so every trixie caller keeps the default.

## Secure bootc assembly

`shared/bootc-secure/mkosi.conf` selects a coherent Forky systemd family
from an isolated low-priority APT source. Its schema-1 image contract is
`shared/bootc-secure/tree/usr/lib/snosi/bootc-secure.json`; Firn consumes
the secure installation subset. The fragment supplies MOK/PCR public
identities and the required initramfs tooling. The sealed UKI command line
carries `lockdown=integrity`
([ADR-0027](../adr/0027-seal-lockdown-into-the-secure-uki-command-line.md)).
When the rootfs ships `usr/sbin/plymouthd` (Snow, Snowfield, Sundog),
`assemble-uki.sh` appends `splash quiet`; Floe keeps the plain line
([ADR-0033](../adr/0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md)).
mkosi `KernelCommandLine=` reaches no bootc product.
[ADR-0067](../adr/0067-use-the-installed-keyboard-at-disk-unlock.md): the
kernel postinstall builds the startup maps with `ckbcomp`, unpacks the
initramfs and exercises the selector and map parser with its own tools.
Only a passing build writes `/usr/lib/snosi/unlock-layout-v1`. Secure
packaging turns this into OCI config label `io.snosi.bootc.unlock-layout=1`
after assembling the signed UKI. `test/bootc-secure-artifact-test.sh`
checks the label and runs the same check in the embedded initramfs.

The fragment's bootc kargs.d file stays, but it does not reach a Type #2 UKI. Private keys
remain caller-owned. `build-images.yml` checks supplied credentials against
`shared/native-ab/keys/mok-2026.crt` and
`shared/native-ab/keys/pcr-signing-2026.pub`; external lab bootc consumers
also depend on that path.

Protected `shared/outformat/image/buildah-package.sh` packaging first chunks
the pristine OCI candidate with `chunkah-package.sh`. The archive of several
GB goes from the stdout of the container to `podman load`, and `podman run` sets
`--log-driver=none`: a log driver would write all of it to a log too.
Candidate-image bootc
computes the storage composefs digest; `shared/bootc-secure/assemble-uki.sh`
uses that digest to build a MOK-signed UKI and signed bootloader stage. The
final image inherits the chunked layers with only `/boot` overlaid, and a
second digest probe must agree. No post-assembly chunk pass is permitted.
The assembler runs ukify inside the pinned candidate, offline, with
read-only credential binds, a public-only writable work area and no retained
private material. ukify embeds the candidate's `/usr/lib/os-release` as `.osrel`.
bootc makes the Type #2 BLS title from `PRETTY_NAME` plus `VERSION_ID`,
and records `VERSION_ID` separately as the entry version. Snow's finalizer
includes its numeric `IMAGE_VERSION` in `PRETTY_NAME` so a user can tell
which Snow build to select when rolling back. Neither the suite version
(`VERSION_ID`, used by updex) nor the image identity fields change. This
labels newly built deployments; it does not relabel an existing entry.
See the [compatibility contract](../bootc-secure-assembly-compatibility.md) for
revalidation triggers and [secure operations](../bootc-secure-operations.md)
for support/evidence limits. The Frostyard bootc/libostree package pair that
this adapter binds is pinned exactly per suite in
`shared/packages/bootc/{trixie,forky}.conf` and
guarded by `test/bootc-secure-static-test.sh`; a change to either version is a
revalidation trigger, not a routine bump.

Before packaging, `probe_rootfs_bootc_version` in `buildah-package.sh` runs
`chroot ROOTFS /usr/bin/bootc --version` and requires
`bootc $BOOTC_SECURE_VERSION`. A path into a rootfs does not activate that
rootfs's dynamic loader and libraries, so the probe uses `chroot` with only
the host `/proc` bind-mounted. It refuses a missing or already-mounted
`ROOTFS/proc`, unmounts its own bind on every exit path, and fails when that
unmount fails, so the mount never reaches an OCI layer or the composefs
identity. The version gate adds no host bootc, host libostree, `bwrap` or APT
prerequisite.

Every TPM-enabled dracut profile (base, Snow and Floe `20-tpm-luks.conf`) that
adds `tpm2-tss` must also force-add the `95tss-user` module: the tpm2-tss
tmpfiles and udev rules run in the initrd and fail there without the `tss`
passwd and group entries (snosi#723). `test/tss-user-initrd-static-test.sh`
enforces it in `validate.yml`.

Forky can change independently of the Frostyard bootc/libostree debs. The
daily `shared/download/forky-versions.json` sentinel creates a review PR
when Debian's systemd source advances. Rebuild a secure profile and execute
`bootc --version` plus `bootc container --help` in its isolated root; also
recheck the Issue 517 `90-image-dissect.rules` inclusion through
`shared/bootc-secure/tree/usr/lib/dracut/dracut.conf.d/35-gpt-auto-udev-rules.conf`
and the systemd-cryptsetup texts that `snosi-health` parses (ADR-0029).
Recheck the rootfs NvPCR masks in
`shared/bootc-secure/finalize/disable-nvpcr.chroot` and the initrd masks from
`90snosi-nvpcr-mask` (#1378).
`test/check-forky-systemd-test.sh` enforces the sentinel consumer and PR
obligations. Signed-PCR-11 LUKS unlock is retained while unused NvPCR writers
are masked. The most recent build-root compatibility recheck is in `AGENTS.md`.

## Runtime update and policy

The base's `bootc-update-stage.timer` starts the stager (through a
[timer-only gate](#metered-connections) on Snow and Snowfield).
`mkosi.images/base/mkosi.extra/usr/libexec/bootc-update-stage` uses
Podman for needed pulls under the strict update policy in
`/usr/lib/snosi/containers/bootc-policy.json` (ADR-0025; the system
`/etc/containers/policy.json` accepts workload images). It prunes dangling
images in the private download store before a pull, stages locked
(`--download-only`), checks that
the staged digest equals the pulled manifest digest, and only then unlocks the
deployment with `bootc upgrade --from-downloaded`, which performs no new fetch.
A deployment staged from a tag that moved stays locked, so it never applies. No
reboot is forced. It writes
`/run/snosi/update-check` atomically on each completed check and maintains
`/run/snosi/update-staged` for the ready notice. The Snow and Snowfield
background service also writes `/run/snosi/update-space-failure` for space
failures. When bootc reports a queued rollback, the stager records
`rollback-queued`, removes the staged-update
notice and leaves the bootc deployments unchanged. The other outcomes are
`current`, `staged`,
`held-rollback` and `failed`. The motd and desktop notifier use recorded
state, which can lag manual deployment changes. The stager's final result
line distinguishes a verified download from a verified unlock; see the
[update state contract](../integration-contracts.md#bootc-status-and-update-state).
The desktop helpers use `libnotify-bin` on graphical products and remember
acknowledged digests across restarts. For the space notice, a successful
check invalidates the acknowledgement using `/var/lib/snosi/update-space-success`.

At shutdown, the `bootc-finalize-staged.service` drop-in syncs `/sysroot` to
reduce the risk of losing merged `/etc`. It also syncs `/boot` and requests a
FAT device cache flush if the ESP is mounted there. It does not mount the
ESP; encrypted installs on bootc 1.17.5 may have no `/boot` automount, in
which case the drop-in does not flush the ESP
([ADR-0072](../adr/0072-flush-bootc-deployment-writes.md)).

### Metered connections

The Snow and Snowfield tree redirects `bootc-update-stage.timer`,
`brew-update.timer`, `brew-upgrade.timer` and `updex-update.timer` to instances of
`snosi-update-unmetered@.service`. After network-online, the dispatcher
uses the base-owned `/usr/libexec/snosi-network-is-metered`, also used by
the [automatic Flatpak updater](../adr/0073-review-flatpak-permission-changes.md).
The helper reads NetworkManager's system-wide D-Bus `Metered` property
via `Properties.Get` with a two-second reply timeout and no service
auto-start.
Only `1` (yes) or `3` (guess yes) causes a skip. Unknown, no
NetworkManager and failed queries leave the original update path available.

A skip completes the dispatcher successfully, logs a deferral and leaves
the original service, bootc deployment state and last check untouched.
On other results it starts and waits for the original service, which still
reports its own failures. The timer schedules do not change; the Homebrew
intervals still count from when the scheduled attempt ends. On the next
run the dispatcher asks again.
It does not interrupt an already running update on a network change.
The bootc instance's separate runtime marker gives the MOTD and
`snosi-update-status` a last-scheduled-run advisory without treating a
skip as a check or a failure. Homebrew and feature deferrals are visible
only in the journal. See the [reader contract](../integration-contracts.md#bootc-status-and-update-state)
and [ADR-0075](../adr/0075-defer-scheduled-updates-on-metered-connections.md).
`test/metered-updates-test.py` exercises the gate with stubbed D-Bus and
systemctl; it does not prove a live timer fired.

### Manual image updates

A program without root can start the same stager through
`/run/frostyard/org.frostyard.SystemImage`
([contract](../specs/system-image-varlink.md),
[ADR-0054](../adr/0054-serve-system-image-updates-over-varlink.md)).
`snosi-system-image.socket` starts `updex system-image-server` for each
connection. `Upgrade` runs the stager and returns its steps and result.
`RollBack` uses a separate polkit action and the same lock to select the
wanted bootc image for the next boot without rebooting.

`snosi-update-status` uses the recorded check as history and live bootc
state for the next boot. `snosi-update-status --check` compares
the followed registry image's version label; `--pkg-diff` compares the
running inventory with the *local* staged inventory, without reading the
network or a mutable dpkg database.

Published images carry `org.opencontainers.image.version` as both a config
label and a manifest annotation, and both equal the image's os-release
`IMAGE_VERSION`. For composefs deployments, bootc 1.17.7 prefers the image
config labels and falls back to the manifest annotation.
`shared/outformat/image/check-image-version.sh` still checks both fields on
the packaged image and on the pushed digest.

The `mkosi.images/base/mkosi.extra/usr/lib/snosi/staged-packages.sh` sidecar
library writes an identity-bound, write-once package inventory and atomically
swaps its `/run/snosi/staged-packages` symlink. The sole shipped producer uses
`digest=sha256:...`; its `version=<14-digit>` parser remains a shared-library
API and is covered by `test/pkg-diff-test.sh`, not a native OS updater.
Missing or mismatched sidecars warn and skip package diff without changing
ordinary status. `bootc-update-stage` captures the image package list before
staging; a capture failure cannot leave a falsely successful stage.

Runtime `/etc` deletions and unit self-disablement break the bootc deployment
merge. Use a persistent `/var` run-once marker instead; the image finalize
keeps masks but removes build-time enablement links from `/etc`, leaving
first-boot presets to recreate them. `check-runtime-etc-guard.sh` and
`check-required-by-guard.sh` prevent these regressions. The base's
`snosi-etc-diff` compares live `/etc` with the booted image's pristine tree;
`preset-reconcile.service` targets unhandled unit names per scope, not
new links for names it already knows. A change of target or a unit's removal
and return does not trigger another direct preset. A new unit's `Also=` can
still enable a known unit that the administrator disabled. Direct preset
targets that systemd reports as masked are skipped. It keeps history, the
last manifest, and the removal list in `/etc/snosi/preset-reconcile/`, so
bootc carries them forward with the enablement links during an upgrade and
uses the older copies on rollback. Removed links stay, and
`snosi-etc-drift-report` reports them, except known inert links such as the
removed Bazaar login link (`user graphical-session.target.wants/bazaar.service`)
and the two global wants links for GNOME Keyring units masked on Trixie Snow
and Snowfield. The three former SSH enablement records (service, socket and
alias) and the scanner socket record (`system sockets.target.wants/saned.socket`)
are also omitted: they represent new-install defaults, not changes to local
enablement on routine upgrades. The exemption matches those manifest entries
only, not other target links or edits to local configuration.

Without a deployment-local snapshot, reconciliation uses the legacy
snapshot and removal report in `/var/lib/snosi` if present, without updating
either legacy file. A unit absent from both can receive an enable-only preset
on that upgrade, even if it was previously disabled. If neither snapshot
exists, reconciliation assumes first-boot or migration presets initialized
that deployment and only seeds history. A failed preset leaves that target
pending for retry. Reconciliation continues with the other targets and
still updates the manifest snapshot and removal report. See
[ADR-0046](../adr/0046-preset-new-unit-names-on-upgrade.md).

That reconciliation runs too late to start a new socket through
`sockets.target` on the current boot. Forky ships a vendor wants link for
`polkit-agent-helper.socket` so desktop authentication works on the first
boot after a suite switch. Trixie has no such unit or link. This does not
change reconciliation or ship a link in `/etc`.

`check-user-tmpfiles-guard.sh` checks tracked source paths and rule contents,
not target mappings, build output or package files. It rejects paths at or
under the unread `usr/lib/user-tmpfiles.d` directory and rules under any
`user-tmpfiles.d/` that name `.config/containers`. The retired rule was
deleted, not moved: per-user policy would hide the system policy ([policy-scope plan, Phase 3](../plans/2026-10-29-container-policy-scope-plan.md#phase-3--retire-rootless-provisioning-done)).

`shared/bootc-secure/tree` masks `systemd-pcrlock-make-policy.service`, and the
drift report skips its old enablement link. The policy of that unit is unused:
disks unlock with the signed PCR 11 policy, and the secure image contract sets
`pcrlock` to an empty value. The saved policy can name PCR values that the other
suite does not have, and the unit can then fail at every boot after a switch. The
mask leaves a policy from an earlier image in the TPM and in
`/var/lib/systemd/pcrlock.json`; `sudo /usr/lib/systemd/systemd-pcrlock remove-policy`
removes both.

`snosi-kargs` builds one MOK-signed, append-only global ESP cmdline addon for
secure bootc installations. It is measured into PCR 12 and excluded from the
signed-PCR-11 unlock policy; consult [the operator contract](../snosi-kargs.md).
The Snow Plymouth theme and bounded DRM/fbcon barrier ship from
`shared/snow/tree/`, including
`shared/snow/tree/usr/lib/systemd/system/plymouth-start.service.d/10-wait-drm.conf`
(also included in the Snow/Snowfield initramfs via `install_items`).
`dracut --no-hostonly` puts Plymouth and the configured theme in the
initramfs of every product that ships it, and the sealed
`splash` argument selects the graphical theme
([ADR-0033](../adr/0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md)).

### Snow SSH enablement

[ADR-0081](../adr/0081-leave-ssh-off-on-new-snow-installs.md) adds the
`08-snow-ssh.preset` file to the shared Snow/Snowfield tree. The build guard
checks for SSH listener enablement in both the stripped manifest and
systemd's remaining unit links. `snow-ssh-first-boot.service` waits for `/var`
and checks Firn's key paths only on a true first boot. The unit flushes key
opt-in enablement before `first-boot-complete.target`. The enablement-model
migration shadows the SSH preset in `/run` for its one migration boot.
See the [SSH validation matrix](testing.md#snow-ssh-default).

## Snow vhost-vsock access

Snow and Snowfield ship `72-snow-vhost-vsock.rules` in their common image tree
on Trixie and Forky ([ADR-0060](../adr/0060-grant-vhost-vsock-access-at-the-snow-seat.md)).
It adds a seat ACL for `/dev/vhost-vsock`, including the static node before
module autoload. Debian's `0660 root:kvm` still applies alongside the ACL.

## Publication input metadata

`shared/download/sysext-checksums.json` pins direct sysext downloads and
triggers sysext builds. If any entry has an `attestation` field,
`shared/download/verify-attestations.sh` requires it to verify
([ADR-0024](../adr/0024-verify-attestations-of-first-party-sysext-debs.md)).
`shared/download/image-checksums.json` pins OCI
profile downloads and triggers image builds. `package-versions.json` tracks
external sysext APT changes as a review sentinel, not an APT version pin;
`forky-versions.json` records the last acknowledged Forky systemd source
version. The weekly dependency and daily package workflows open PRs, never
auto-merge. The retained ISO publish scripts in `shared/native-ab/publish/`
promote a signed Firn index at `isos/native/v1/` using a protected signing
credential; ISO retention is not automated.
See [CI/CD](ci-cd.md) for publication gates.
