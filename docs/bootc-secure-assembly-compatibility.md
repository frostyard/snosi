# Bootc Secure Assembly Compatibility Contract

`shared/bootc-secure/assemble-uki.sh` is a maintained compatibility adapter
for the Frostyard `bootc` package version recorded in
`shared/bootc-secure/tree/usr/lib/snosi/bootc-secure.json` at
`assembly.bootc_version`. That field is the canonical active version; the
derived `assembly.compatibility` value identifies the matching assembly
contract. This adapter is not an upstream-stable bootc interface.

The chunk-before-seal ordering this contract pins is decided in
[ADR-0012](adr/0012-chunked-layers-cadence-xattrs-chunk-before-seal.md).

## Pinned behavior

The adapter requires the behavior below. The dated evidence applies only
to the versions and roots tested.

1. A pristine OCI image can be chunked with the pinned chunkah operation before
   it runs the hidden command
   `bootc container compute-composefs-digest-from-storage IMAGE` and return one
   128-hex-character composefs ID.
2. Adding files only below `/boot` to an image derived from that chunked
   candidate does not change that OCI-derived ID.
3. Direct `ukify build` can produce a MOK-signed UKI with the exact command
   line `rw composefs=?<ID> lockdown=integrity`: `rw`, exactly one
   `composefs=?<ID>` argument and `lockdown=integrity`
   ([ADR-0027](adr/0027-seal-lockdown-into-the-secure-uki-command-line.md)),
   with `splash quiet` appended when the rootfs ships `plymouthd`
   ([ADR-0033](adr/0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md)).
   The UKI has one kernel/initramfs pair, an RSA-2048 PCR public key, and four
   PCR policies per signer.
4. `bootc install to-filesystem` consumes the resulting image as a Type #2 UKI
   deployment without raw `linux` or `initrd` BLS fallback.
5. Forky `systemd-ukify` ships executable `/usr/bin/ukify`. The package is
   not version-pinned: the secure fragment selects `systemd-ukify/forky`, so the
   candidate gets whatever Forky carries at build time, and nothing checks its
   version or hash. Observed versions: `261.1-3` when this contract was written
   (package SHA-256
   `817b8ea0a8953f9fb4b42d91f04ed1511bbb1e76cee466497dfb955cb246aa34`, recorded
   history only) and `262-1` since 2026-09-28. On 2026-09-29, 262-1's
   `ukify build` passed local secure assembly plus
   `test/bootc-secure-artifact-test.sh` on floe. Protected main run
   36479923888 had already done the same for floe on 2026-09-28. systemd 262
   changes only `ukify inspect --json` output, which this path does not use.
   `262.2-1` since 2026-11-19: its `ukify.py` changes (stricter
   `--pcr-banks` and `--phases` list parsing, zstd zboot decompression, the
   EFI firmware header magic, key-output conflict checks) do not change the
   arguments of `assemble-uki.sh`; its `--phases` value has no empty entry.
   The first secure assembly on `262.2-1` was `build-images.yml` run
   [44613355607](https://github.com/frostyard/snosi/actions/runs/44613355607) on main, 2026-11-19 (see "Forky systemd family rechecks"
   below).
6. Direct ukify runs inside the chunked first-pass candidate; that candidate's
   bootc remains storage-digest authority.
7. Final host byte comparisons depend on first-pass `cp -a` identity.
8. Candidate ukify runs with network disabled and all Linux capabilities dropped.
   It runs with `--entrypoint=/usr/bin/ukify`, so a future image `CMD` or
   `ENTRYPOINT` cannot intercept the ukify arguments, and with
   `--security-opt label=type:unconfined_t` instead of `:z`/`:Z` bind
   suffixes, which would relabel host credential files. It uses no Podman
   secrets, no credential directory mount and no retained container
   (`--rm`).
   It runs as the common numeric owner of its mode-0600 credentials; mismatches
   fail before Podman.
   Its authoritative active and optional previous PCR public identities remain
   outside the writable work mount; exposed copies must match after execution.
9. Protected run `30579247524` showed that this unprivileged candidate cannot
   read a mode-restricted in-image initramfs. The adapter canonicalizes each
   discovered in-root kernel/initrd source, stages only byte-identical mode-0644
   public copies at `/run/snosi-ukify-work/linux` and
   `/run/snosi-ukify-work/initrd`, and passes those fixed paths to ukify. It
   compares both exposed copies against their canonical protected rootfs sources
   after execution and compares final UKI sections against those originals.
   Symlink escapes are rejected; valid relative and rootfs-absolute internal
   symlinks resolve to their canonical source. The work mount holds no
   protected-mode duplicate or private credential; rootfs originals remain the
   sole authoritative protected inputs.

The cited protected run failed before validation, push, signing, or promotion;
this fixture-covered behavior is not live secure-publication evidence.

`buildah-package.sh` makes a first, unsigned-label OCI image, chunks it with
the pinned chunkah operation, and obtains the authoritative storage digest
through that chunked candidate's own bootc binary. Every digest probe runs
through the single shared helper `shared/bootc-secure/storage-digest-probe.sh`
(`snosi_storage_composefs_digest`, sourced by `buildah-package.sh`,
`assemble-uki.sh`, and `test/bootc-secure-spike-test.sh` — never re-inline the
`podman run` shape). The helper binds a host-filesystem scratch directory over
the container's `/var/tmp`: bootc hardcodes its temporary composefs repository
at `/var/tmp` inside the container (`TMPDIR` is ignored), observed on 1.16.8
and not re-checked since, so the bind stays; the 1.17.1 and 1.17.3 probes passed with
it. composefs object writes use `O_TMPFILE`, which fuse-overlayfs does not
support
— GitHub runner image ubuntu24/20260810.271 (podman 5.8.4) forces
`mount_program = fuse-overlayfs`, and without the bind every probe fails with
`os error 95`. The mount changes only the execution environment; the digest is
computed from containers-storage content and is unaffected (proven on runner
image 20260810.271, 2026-08-13). It invokes the assembler,
then derives the final image from the chunked candidate and overlays only the
assembled `/boot` tree. The final candidate's own bootc performs the second and
only other digest probe, which must return the authoritative digest exactly.
There is no protected post-assembly chunk pass. The final image is labelled
`io.snosi.bootc.secureboot-capable=true` only after that comparison and the
credential scan pass. Non-secure builds explicitly carry `false`; key presence
is never a capability signal.

## Build-input package pin

Each suite pins its own exact Frostyard build pair for every OCI bootc
profile. `shared/packages/bootc/mkosi.conf` includes the two suite fragments,
and the fragment of the build's suite applies (ADR-0037). The shared fragment
holds no bootc, libostree-1-1 or libgpgme entry.

Both suites select bootc 1.17.7 / libostree 2026.8 from the
[frostyard/bootc-debian release `bootc-1.17.7-ostree-2026.8-202612311056`](https://github.com/frostyard/bootc-debian/releases/tag/bootc-1.17.7-ostree-2026.8-202612311056),
published on 2026-12-31 from
[`3339cccf`](https://github.com/frostyard/bootc-debian/commit/3339cccf85b3dd532093e23e807cf13c0e99cc6b).
`shared/packages/bootc/trixie.conf` selects:

- `bootc=1.17.7-frostyard202612311056~deb13`
- `libostree-1-1=2026.8-frostyard202612311056~deb13`
- `libgpgme11t64`

Its contract is `shared/bootc-secure/tree/usr/lib/snosi/bootc-secure.json`.

Forky pins its own pair. `shared/packages/bootc/forky.conf` selects:

- `bootc=1.17.7-frostyard202612311056~deb14`
- `libostree-1-1=2026.8-frostyard202612311056~deb14`
- `libgpgme45` (the forky name of `libgpgme11t64`; the forky libostree
  depends on it)

Forky has its own contract copy,
`shared/bootc-secure/suite/forky/tree/usr/lib/snosi/bootc-secure.json`.
`shared/bootc-secure/forky.conf` adds that tree after
`shared/bootc-secure/tree`, so the forky file replaces the trixie file in a
forky image. The copy now equals the trixie contract in all fields. The
copy and its 3 movable fields stay so the suites can diverge again:
`assembly.bootc_version` (`1.17.7`), `assembly.compatibility`
(`bootc-1.17.7-storage-digest-v1`) and `installer.minimum_versions.bootc`
(`1.17.7`). Host-side secure assembly reads the contract of the suite that
`SNOSI_BOOTC_SECURE_SUITE` selects (unset is trixie;
[ADR-0038](adr/0038-publish-signed-forky-test-images.md)):
`assemble-uki.sh`, `buildah-package.sh` and `ci/verify-published-image.sh`
load it through `shared/bootc-secure/compatibility.sh`, and the packager fails
when the rootfs `VERSION_CODENAME` is of another suite.

bootc 1.17.4 and later do not write `timeout 5` to the ESP `loader/loader.conf` at
install (upstream commit `cbd34248659c3c95de03032de3d2c5f6a1f92e1b`,
"sd-boot: Pick loader.conf from the image"). They copy
`/usr/lib/bootc/install/systemd-boot/loader.conf` from the image after
`bootctl install`. Without that file, the systemd-boot menu is hidden. The
shared tree ships
`shared/bootc-secure/tree/usr/lib/bootc/install/systemd-boot/loader.conf`
with the single line `timeout 5`, reaching both suites for the same
5-second menu.

ostree 2026.6 fixes
[ostree#3681](https://github.com/ostreedev/ostree/issues/3681): with libostree
2026.5, a system Flatpak update that applies a static delta fails.
libostree 2026.7 fixes
[GHSA-phq3-47fg-9gvv](https://github.com/ostreedev/ostree/security/advisories/GHSA-phq3-47fg-9gvv)
(a pull with `sign-verify-summary=true` skipped the summary signature check
when the remote served no summary) and
[GHSA-67f3-qw4m-mv3w](https://github.com/ostreedev/ostree/security/advisories/GHSA-67f3-qw4m-mv3w)
(an unsigned static delta index could make a mirror abort the pulling
process), and [ostree#3690](https://github.com/ostreedev/ostree/pull/3690)
(finalize through the boot fd), which changes the ostree backend's
finalize; snosi installs with `--composefs-backend`.

The pin scope is those fragments only. They add no global APT preference and
change no sysext or base package selection; every other entry in the shared
fragment stays a floating Debian or Forky selector.
`test/bootc-secure-static-test.sh` enforces the exact selectors of each suite.
It requires the upstream part of each bootc package version to agree with
`assembly.bootc_version` of that suite's contract (the full Debian version
does not equal that field). It requires each contract to be consistent, as
`shared/bootc-secure/compatibility.sh` requires, and the forky contract to
equal the trixie contract except the 3 bootc fields. It requires each suite
fragment to match only its own `Release=`, and all four product profiles
(`floe`, `snow`, `snowfield`, `sundog`) to include the shared fragment. It
rejects a removed, floating or disagreeing entry. The guard proves selector
values and version agreement only; it cannot show that revalidation occurred.

The fragment also runs `shared/packages/bootc/finalize/bootc-pair.chroot` in
every OCI bootc build, so the PR mechanics builds and the main secure builds
check the pair that the image ships: `bootc --version` names
`assembly.bootc_version`, the hidden storage-digest command exists, and
`libostree-1-1` is at least 2026.6 (the ostree#3681 floor). The static test
runs it against stubs, and rejects a pinned libostree below that floor. The
guard shows that the fixed library is in the image. It does not run a
static-delta Flatpak update; that needs a booted image and a remote that
serves static deltas, which is lab work.

### Pair evidence: 1.17.7 / 2026.8 (2026-12-31)

Package availability was checked against the signed `InRelease` files at
<https://repository.frostyard.org/debian/>: `gpgv` with the build sandbox's
Frostyard key, SHA-256 verification of `image/binary-amd64/Packages.gz` for
both suites, then SHA-256 and `dpkg-deb -f` checks on the four listed debs.
This verifies the published package versions, not the assembled image.

- **Live Snow, reported by the delivery desk on 2026-12-31:** on Trixie and
  Forky, images built at snosi `11c8954d` passed with Secure Boot on and test
  keys: update through Snow's updater, rollback to the older deployment and
  back, TPM unlock on every test boot, recovery-key unlock, fresh install
  and a real Flatpak delta update. On the encrypted test installs, `/boot`
  had an automount with 1.17.7 but not with 1.17.5.
- **Installer, separately reported:** the Firn ISO from
  [run 52954758706](https://github.com/frostyard/snosi/actions/runs/52954758706)
  (2026-12-31, snosi `baeccff9`) installed published Trixie Snow. The run
  built the ISO; the lab reported the install. This is not a
  release-signed update to the new pair.
- **Limits:** the update started from older Snow rebuilt with test keys,
  not from published Snow. Release-key signing, TPM unlock across a
  release-signed update, and live validation on the newer main base
  (`3f8d4ac1`) were not shown. These results do not report the full Task 1–3
  rootfs and Task 5 artifact/negative check results. The mandatory checks
  below and the separate release-key artifact check still apply.

### Pair evidence: 1.17.5 / 2026.7 (2026-12-14)

1.17.5 fixes two composefs advisories:
[GHSA-9889-q45r-84v7](https://github.com/bootc-dev/bootc/security/advisories/GHSA-9889-q45r-84v7)
(after a failed root setup, the initramfs could switch root into the
unverified `/sysroot`) and
[GHSA-g77m-w5pv-gphg](https://github.com/bootc-dev/bootc/security/advisories/GHSA-g77m-w5pv-gphg)
(the strict fs-verity policy came from unsigned repository state). The first
fix is in the initramfs, so an installed host gets it only with a new image,
and a rollback entry built with an older bootc keeps the old initramfs. The
second changes strict mode only: snosi seals `composefs=?<digest>`, where
fs-verity stays optional.

- Packages: the 4 debs were downloaded from repository.frostyard.org and
  matched the SHA256 of the `image` index of trixie and forky, whose
  InRelease files verify with the Frostyard key.
- Rootfs probe: the published trixie Floe `20261213131106` and forky Floe
  `forky-20261128124714` rootfs, both with 1.17.4/2026.7 (build
  202611180102), were each moved to exactly the new pair with `dpkg -i` and
  run in a rootfs-only bwrap sandbox. After the move, `bootc --version`
  printed `bootc 1.17.5` in both, `bootc container --help` and
  `bootc container compute-composefs-digest-from-storage --help` exited 0, and
  `ldd` resolved `libostree-1.so.1` from the new package. Both help texts are
  byte-identical to the old pair of each suite and between the suites.
- `bootc-pair.chroot` passed in both rootfs against the new contract
  (`bootc 1.17.5, libostree-1-1 2026.7-frostyard202611241429~deb13` and
  `~deb14`, storage-digest command present), and failed in both against the
  old contract (`expected bootc 1.17.4, observed bootc 1.17.5`).
- Digest stability: on one fixed tree (836 MiB, 3607 entries: `etc`,
  `usr/bin`, `usr/lib/systemd`, `usr/lib/os-release`, empty `boot` and
  `sysroot`, all mtimes 0), all four combinations (old and new pair of trixie
  and of forky) print the same `compute-composefs-digest` value for
  `--erofs-version v1` and for `v2`, in 2 runs each. Agreement for that tree
  only, not a source-level proof.
- Initramfs: `dracut --force --no-hostonly --reproducible --zstd` succeeded in
  both new-pair rootfs. The rebuilt image links `bootc-root-setup.service`
  from `initrd-root-fs.target.requires`; the published images link it from
  `.wants`.
- Booted check, outside secure assembly: each rootfs with the new debs and
  initramfs, installed with `bootc install to-disk --composefs-backend
  --filesystem btrfs` and an unsigned test UKI (`rw composefs=?<storage
  digest> lockdown=integrity console=ttyS0`), in QEMU/OVMF with Secure Boot
  off and no LUKS or TPM. The fresh install booted on trixie and forky, and
  `bootc status` reported the verity digest of the UKI. On trixie, a 1.17.4
  install ran `bootc switch --transport oci` to the 1.17.5 image, booted it,
  ran `bootc rollback`, and booted the 1.17.4 image again.
- Failed root setup: with a second `composefs=` argument appended, both suites
  stayed in the emergency loop and did not switch root. The trixie 1.17.4
  initramfs did the same, so this check does not reproduce
  GHSA-9889-q45r-84v7 and is not a before/after proof of the fix.
- Upstream: bootc v1.17.4..v1.17.5 was read. Besides the 2 fixes, it prefers
  an XBOOTLDR partition for boot entries when one exists (no XBOOTLDR layout
  was found in snosi or Firn), and replaces a tmpfiles drop-in with
  `bootc-early-tmpfiles.service`, which started on the booted trixie image.
  libostree stays at 2026.7.
- Not shown by the checks above or the revalidation below: assembly in the
  publication workflows with the release keys, Snow, Snowfield and Sundog,
  real hardware, an update or rollback through the secure chain, and any update
  or rollback on forky.

**Secure revalidation (1.17.5), 2026-12-14:** the Mandatory revalidation
(below) passed on Floe rootfs of trixie and forky built with exactly this
pair, with throwaway MOK and PCR keys, in a QEMU VM with a software TPM. Tasks
1 to 3 used the tests of `frostyard/snosi#1462` at revision `e342652b`.

- Task 1-3 rootfs proof, both suites: the fixtures, the sealed UKI composefs
  binding with a Buildah round-trip, the two-pass OCI UKI on an encrypted DPS
  root with a Type #2-only boot layout, and the shim/MOK Secure Boot chain with
  signed PCR 11 LUKS unlock, unattended reboot and recovery unlock. The boot
  with an unenrolled MOK was refused: shim refused the loader on trixie; on
  forky systemd-boot ran and its load of the UKI failed with a security
  violation. Forky differs because its installed systemd-boot also carries a
  Debian signature. A second pre-enrollment boot, on both suites, gave shim a
  loader signed by the throwaway MOK alone, and shim refused it; after MOK
  enrollment, shim started that same loader.
- Task 5, both suites: the live artifact test with
  `SNOSI_REQUIRE_GPT_AUTO_VALIDATION=1`, its fixtures, the negative fixtures
  and the NvPCR negative fixtures. The forky initramfs was unpacked with the
  `lsinitrd` of dracut 113.
- Digest format: on both suites the production storage digest (which
  `assemble-uki.sh` seals into `composefs=?`) equals the explicit EROFS V1
  digest and differs from V2. `bootc container ukify` seals both, the V1 digest
  as `composefs.digest=?v1-sha512-12:`, which the initramfs tries first, and the
  V2 digest as `composefs=?`, so the Task 1 gate compares both. Tasks 2 and 3
  boot the V1 digest in `composefs=?` as production does. The v1.17.5 initramfs
  looks the image up by the hex digest in either case [source read].

Publication is a separate check, because secure-build runs only on `main`. On
trixie, `Validate locally assembled secure artifact` in the first main
`build-images.yml` run after the pin runs before `Push immutable version tag`,
so a failure publishes nothing for that product. On forky, the first
`forky-publish.yml` publish run that builds each product after the pin runs
that check, whether automatic or dispatched.

### Pair evidence: 1.17.4 / 2026.7 (2026-11-22)

- Packages: the 4 debs were downloaded from repository.frostyard.org and
  matched the SHA256 of the `image` index of trixie and forky, whose
  InRelease files verify with the Frostyard key.
- Rootfs probe: the published trixie Floe `20261122174320` and forky Floe
  `forky-20261117162644` rootfs were each moved to exactly the new pair with
  `dpkg -i` and run in a rootfs-only bwrap sandbox. Before the move, each
  ran its old pair (trixie 1.17.3/2026.6, forky 1.17.4/2026.6). After it,
  `bootc --version` printed `bootc 1.17.4` in both, `bootc container --help`
  and `bootc container compute-composefs-digest-from-storage --help` exited
  0, and `ldd` resolved `libostree-1.so.1` from the new package. Both help
  texts are byte-identical to the old pair of each suite and between the
  suites (trixie 1.17.3 to 1.17.4 included).
- `bootc-pair.chroot` passed in both rootfs against the new contract
  (`bootc 1.17.4, libostree-1-1 2026.7-frostyard202611180102~deb13` and
  `~deb14`, storage-digest command present), and failed on trixie against
  the old 1.17.3 contract (`expected bootc 1.17.3, observed bootc 1.17.4`).
- Digest stability: on one fixed tree (784 MiB, 3607 entries: `etc`,
  `usr/bin`, `usr/lib/systemd`, `usr/lib/os-release`, empty `boot` and
  `sysroot`, all mtimes 0), all four combinations (trixie 1.17.3/2026.6,
  forky 1.17.4/2026.6, trixie 1.17.4/2026.7, forky 1.17.4/2026.7) print
  the same `compute-composefs-digest` value for `--erofs-version v1` and
  for `v2`, in 2 runs each. Agreement for that tree only, not a source-level
  proof.
- Upstream: bootc v1.17.3..v1.17.4 was read for the forky pair (below);
  for trixie it adds the `loader.conf` change (handled with the shared
  `loader.conf`), `install: Reject a config stateroot on composefs-only
  images` (snosi ships no install config with a stateroot) and
  `generator: skip fstab editor for read-only root`. libostree
  v2026.6..v2026.7: the 2 advisories, `bootconfig: reject newlines when
  writing loader entries`, `lib/refs: Validate collection IDs read from
  summaries and repos` and ostree#3690; the package depends on the same
  libraries as 2026.6.
- Secure assembly on bootc 1.17.4 (with libostree 2026.6) already passed on
  forky for all four products: forky-publish runs
  [44125211959](https://github.com/frostyard/snosi/actions/runs/44125211959)
  (floe `forky-20261117162644`),
  [44125233050](https://github.com/frostyard/snosi/actions/runs/44125233050)
  (snow `forky-20261117162606`),
  [44125259062](https://github.com/frostyard/snosi/actions/runs/44125259062)
  (snowfield `forky-20261117162734`) and
  [44125281364](https://github.com/frostyard/snosi/actions/runs/44125281364)
  (sundog `forky-20261117162653`), 2026-11-17, each with
  `bootc-pair: bootc 1.17.4, libostree-1-1 2026.6-frostyard202611132023~deb14`
  and both `Image packaged` lines.
- Not shown at the time: this forky pair in secure assembly (the forky
  secure evidence then was the 1.17.4/2026.6 runs above). A lab install showing
  the 5-second menu on trixie, and a booted static-delta Flatpak update,
  are not done.

**Secure revalidation (trixie, 2026-11-23):** as for 1.17.3 (below), no
pre-merge build could run the full Task 1-3 rootfs proof and the Task 5
artifact and negative tests that Mandatory revalidation (below) requires,
because secure-build runs only on `main` (the `native-build` environment
allows only `main`). The first main `build-images.yml` run after the pin
([#1368](https://github.com/frostyard/snosi/pull/1368)) is that
revalidation; `Validate locally assembled secure artifact` runs before
`Push immutable version tag`, so a failure would have published nothing. It
passed:
[run 45111303366](https://github.com/frostyard/snosi/actions/runs/45111303366)
at `95298263227a6a057f93a403a42948a589207188` (2026-11-23). In each of the
four secure-build legs, `bootc-pair.chroot` reported `bootc 1.17.4,
libostree-1-1 2026.7-frostyard202611180102~deb13, storage-digest command
present`, the second storage-digest probe matched the first (the build
prints `Image packaged` for the version tag only after that comparison), the
locally assembled and the published secure artifact validations passed, and
the initramfs gpt-auto structural validation passed. Published, signed and
attested, with
`io.snosi.bootc.secureboot-assembly=bootc-1.17.4-storage-digest-v1`, and
promoted to `latest`:

| Product | Version | Digest |
| --- | --- | --- |
| floe | `20261123042359` | `sha256:5996f1b8743578e0c2d65c266cd69d28fca7f31a960415b6f8cf4135a3a4107e` |
| snow | `20261123042417` | `sha256:59bf3480f795b3f09f3fd851760b3976212c3742330380cec66cfaa04133c0a2` |
| snowfield | `20261123042348` | `sha256:8cbe202d504e317ee403fe8d91c1eba7cf7f7b9110d76d5b42f53ebf193740f2` |
| sundog | `20261123042324` | `sha256:59b7bd814266bc065437ffa7efc670b36aaf43482d0352dfcfd23aea966558df` |

Evidence for the earlier trixie pair 1.17.3 / 2026.6 (2026-11-04, history):

- Rootfs probe: a clean `debian:trixie` container installed exactly this pair
  from the Frostyard repository. `bootc --version` printed `bootc 1.17.3`,
  `bootc container --help` and
  `bootc container compute-composefs-digest-from-storage --help` ran, and
  `bootc-pair.chroot` passed. The hidden command's help text is byte-identical
  to 1.17.1 (same `--erofs-version` option, default `v1`). `bootc container
  --help` adds only the new `aboot` subcommand.
- Digest stability: on one fixed tree (all mtimes 0), 1.17.1 and 1.17.3 print
  the same `compute-composefs-digest` value for `--erofs-version v1` and for
  `v2`, deterministically across runs. This shows agreement for that tree
  only; it is not a source-level proof that the algorithm is unchanged.
- Upstream v1.17.1..v1.17.3 (71 commits, read by subject only): no subject
  names the hidden command or the composefs digest computation. Install and ESP changes
  add aboot and explicit repart directories, select the booted ESP by
  `LoaderDevicePartUUID`, and strip the efivarfs attribute header when bootc
  reads EFI variables; the Type #2 install is re-proven only by the main secure
  build and a lab install. `container: Replace composefs digest kargs
  instead of append` changes only `bootc container ukify`, which snosi does
  not use (direct ukify). `fix: distinguish OCI manifest annotations from
  config labels` keeps the manifest annotation first; snosi sets both
  (#1125). New: bootc now stages global UKI addons with an update (it copies
  `loader/addons` to `loader/addons.staged` and swaps the two at finalize)
  and garbage-collects unreferenced `bootc_composefs-*` global addons. GC
  does not touch `50-snosi-cmdline-local.addon.efi`; `snosi-kargs` mirrors
  `apply` and `revert` into the staged copy so the swap does not undo them
  (see `docs/snosi-kargs.md`).
- PR mechanics builds of all four products with this pair, with
  `bootc-pair.chroot` in each build.

**Secure revalidation (exception accepted by Brian, T846a, 2026-11-04):** no
pre-merge build could run the full Task 1-3 rootfs proof and the Task 5
artifact and negative tests that Mandatory revalidation (below) requires,
because secure-build runs only on `main` (the `native-build` environment
allows only `main`). Brian accepted the first main build as that
revalidation. It passed:
[run 41939252558](https://github.com/frostyard/snosi/actions/runs/41939252558)
at `144bdacb81bbe670833c0a373e207a25d3e5d064` (2026-11-05). In each of the
four secure-build legs, `bootc-pair.chroot` reported `bootc 1.17.3,
libostree-1-1 2026.6-frostyard202611042030~deb13, storage-digest command
present`, the second storage-digest probe matched the first (the build
prints `Image packaged` only after that comparison), the locally assembled and
the published secure artifact validations passed, and the initramfs gpt-auto
structural validation passed. Published, signed and attested, with
`io.snosi.bootc.secureboot-assembly=bootc-1.17.3-storage-digest-v1`, and
promoted to `latest`:

| Product | Version | Digest |
| --- | --- | --- |
| floe | `20261105001249` | `sha256:35cb54004c2b4eac084c127986aa0def77e71b9c6c775c9369da43648d3783cf` |
| snow | `20261105001236` | `sha256:82f06d9f3defffa0c74b072f11139c8596037431d6270aea883b83c23698a3ba` |
| snowfield | `20261105001345` | `sha256:92fb0e4dfa6ac1ee04974b23fbd1bc78c2ae98ee7266fad3e20e4775246cf467` |
| sundog | `20261105001226` | `sha256:a32c0c2751ccabdae09e521cee344edc47bd06177f79ba7ee58e3da40f7bc4e8` |

Not done yet: an N (1.17.1) to N+1 (1.17.3) lab lifecycle run, and a booted
static-delta Flatpak update (ostree#3681).

### Forky pair evidence (1.17.4 / 2026.6, history)

The forky pair is the frostyard/bootc-debian release
`bootc-1.17.4-ostree-2026.6-202611132023` (Build run 43501170071, source
`6f0df0d8c3f20fc1e94fb27082bdf32a85c19718`), read from the `image` component
of the forky index at repository.frostyard.org on 2026-11-13. Evidence
(2026-11-13):

- Rootfs probe: a clean `debian:forky` container installed exactly this pair
  from the Frostyard repository, with `libgpgme45` 2.2.0-2. `bootc --version`
  printed `bootc 1.17.4`, `bootc container --help` and
  `bootc container compute-composefs-digest-from-storage --help` ran, and
  `bootc-pair.chroot` passed against the forky contract copy. Both help texts
  are byte-identical to 1.17.3 from the trixie pair, probed the same way in a
  clean `debian:trixie` container.
- Digest stability: on one fixed tree (all mtimes 0, with `boot` and `sysroot`
  directories), 1.17.3 on trixie and 1.17.4 on forky print the same
  `compute-composefs-digest` value for `--erofs-version v1` and for `v2`, in
  2 runs each. This shows agreement for that tree only; it is not a
  source-level proof that the algorithm is unchanged.
- Upstream v1.17.3..v1.17.4 (27 commits, read by subject, and by diff where a
  subject touches an install path that snosi uses): `sd-boot: Pick loader.conf
  from the image` changes the installed menu timeout (handled above with the
  shared `loader.conf`). `prepare-install: Check for composefs cmdline in UKI
  Addons` rejects a composefs command line in a global addon at install prep;
  `snosi-kargs` refuses every `composefs=` argument (`dangerous_reason`), and
  Firn installs no addon.
  `gc: Only GC UKI Artifacts if boot type is UKI` narrows GC to UKI boots,
  which is the snosi boot type. `container aboot/ukify: allow specifying
  --erofs-version=v1-only` changes commands that snosi does not use. No
  subject names the hidden storage-digest command.
- The forky mechanics build of Floe runs `bootc-pair.chroot` against this
  pair.

Forky secure assembly path: `.github/workflows/forky-publish.yml` (main
only) builds the forky products (Floe, Snow, Snowfield and Sundog on an
automatic run, 1 of them on a dispatch) with `SNOSI_BOOTC_SECURE_SUITE=forky`,
assembles and validates the secure artifact against the forky contract, and
publishes it under an immutable `forky-<version>` test tag if it advances the
published commit or refreshes the same source with a newer version (ADR-0076).
It moves `:forky` after the pushed image passes its checks, unless the tag is
held. A `promote=true` dispatch can move it back (ADR-0051).

The forky-publish runs listed above (2026-11-17) were the secure-assembly
and publication evidence for 1.17.4/2026.6. There is no lab install, update
or rollback record for that pair on Forky here.

Previous pins (history):

- Both suites `bootc=1.17.5-frostyard202611241429~deb13`/`~deb14` with
  `libostree-1-1=2026.7-frostyard202611241429~deb13`/`~deb14`, from the
  [frostyard/bootc-debian release `bootc-1.17.5-ostree-2026.7-202611241429`](https://github.com/frostyard/bootc-debian/releases/tag/bootc-1.17.5-ostree-2026.7-202611241429)
  (source `7592fab7e6d0fdd1e54f8d3160e46531dd44a622`; 2026-12-14 evidence above).

- Both suites `bootc=1.17.4-frostyard202611180102~deb13`/`~deb14` with
  `libostree-1-1=2026.7-frostyard202611180102~deb13`/`~deb14`, from the
  frostyard/bootc-debian release `bootc-1.17.4-ostree-2026.7-202611180102`
  (evidence above, trixie main run 45111303366).
- Trixie `bootc=1.17.3-frostyard202611042030~deb13` with
  `libostree-1-1=2026.6-frostyard202611042030~deb13`, from the
  frostyard/bootc-debian release `bootc-1.17.3-ostree-2026.6-202611042030`
  (Build run 41907166706; evidence above, main run 41939252558).
- Forky `bootc=1.17.4-frostyard202611132023~deb14` with
  `libostree-1-1=2026.6-frostyard202611132023~deb14`
  (frostyard/bootc-debian run 43501170071).
- `bootc=1.17.1-frostyard202610252315~deb13` with
  `libostree-1-1=2026.5-frostyard202610252315~deb13`, from source SHA
  `7927290da94822f05a0b2ae9cb15c67187db7e4a` (draft PR #1151, never merged).
  [Run 40315411491](https://github.com/frostyard/snosi/actions/runs/40315411491)
  built all four products as mechanics builds;
  [run 40370164077](https://github.com/frostyard/snosi/actions/runs/40370164077)
  built Snow secure (both probes agreed, artifact validation passed, signed tag
  `20261026133822`, `latest` did not move); lab run
  `run-snow-bootc-lifecycle-l6596` (2026-10-26, frostyard/lab#160) staged and
  booted N+1 `20261026133822` (1.17.1) from N `20261025113924` (1.16.8), ran
  `bootc rollback`, and N booted again
  (`PASS: verified_five_fresh_boots;fsverity_known_defect=7.2.11+deb14-amd64`).
  The rootfs check ran `bootc --version`, `bootc container --help` and the
  hidden command's `--help` in a rootfs-only bwrap sandbox of that tag, with
  Forky systemd 262-1.
- `bootc=1.16.8-frostyard202610040153~deb13` with
  `libostree-1-1=2026.3-frostyard202610040153~deb13`. Its evidence was
  [run 40229646374](https://github.com/frostyard/snosi/actions/runs/40229646374),
  which built all four products with exactly those two versions, and
  [run 40245723511](https://github.com/frostyard/snosi/actions/runs/40245723511),
  which built all four rootfs products and then failed before publication with
  `expected bootc 1.16.8, observed bootc 1.17.1`. The floating entries had
  resolved to the then-current APT candidates: bootc 1.17.1, and libostree
  2026.5. That failure is why the pin exists.

The pin is not a compatibility claim for any other version. A later bootc
needs its own evidence before it can replace the pin.

Follow-up to #1130: upstream bootc commit `9aad3dd87` (first in v1.16.12,
contained in v1.17.1 and later) passes the config verity and skips the full
composefs re-hash of every layer at stage time. That re-read was the
stage-time trigger of the spurious Btrfs fs-verity `FILE CORRUPTED!` reports in
[#1130](https://github.com/frostyard/snosi/issues/1130). In l6596 the stager
was still 1.16.8, so the effect is first observable when a 1.17.1 or later host
stages a later update. The kernel defect stays.

## Forky systemd family rechecks

`shared/download/forky-versions.json` records the Forky `systemd` source
version whose four rechecks last passed (`shared/download/check-forky-systemd.sh`
lists them). The family itself is not pinned: every build installs the
current `<pkg>/forky`.

**262-1 to 262.2-1 (2026-11-19, frostyard/snosi#1349):**

1. Bootc build/root check. The 4 `mechanics-build` jobs of #1349 (run
   44575109852) installed the whole family at 262.2-1, and
   `bootc-pair.chroot` passed in each (bootc 1.17.3, libostree-1-1
   2026.6, storage-digest command present). The published Floe
   `20261118181423` rootfs, moved to exactly 262.2-1 for all 21 installed
   packages of the `systemd` source and with nothing else changed, ran
   `bootc --version` (`bootc 1.17.3`), `bootc container --help` and
   `bootc container compute-composefs-digest-from-storage --help` in a
   rootfs-only bwrap sandbox, each with exit 0.
2. Issue 517. `rules.d/90-image-dissect.rules` is identical in upstream v262
   and v262.2 and in the 2 rootfs above (it carries the
   `gpt-auto-root-luks` symlink rules at lines 23-24). The dracut 106 log of
   the #1349 Floe build lists it in the initramfs.
3. NvPCR masks. The 4 definitions (`cryptsetup`, `hardware`, `login`,
   `verity`), the units `systemd-pcrproduct.service` and
   `systemd-pcrlogin@.service`, and their Debian install lines are unchanged;
   the image file lists of `usr/lib/nvpcr`, `usr/lib/systemd/system` and
   `usr/lib/systemd` are unchanged; the #1349 builds report both units
   masked. v262.2 makes an unauthorized NvPCR initialization a graceful skip
   (`systemd-tpm2-setup` exits `EX_CONFIG`, `systemd-pcrextend --graceful`
   skips `ENETDOWN`). That reduces the harm of an unmasked writer but does
   not make NvPCRs usable: snosi UKIs still carry no initrd NvPCR policy. The
   masks stay.
4. snosi-health cryptsetup texts. All texts that `snosi-health` S5 matches
   are unchanged in `src/cryptsetup/cryptsetup.c`,
   `src/shared/cryptsetup-tpm2.c` and `src/shared/tpm2-util.c` of v262.2.
   v262.2 separates `-EUCLEAN` from a policy mismatch: it now logs "PCR
   values kept changing while unsealing the TPM2 secret, giving up..."
   followed by "TPM2 operation failed, falling back to traditional
   unlocking: Structure needs cleaning" (v262 logged "TPM policy does not
   match current system state"). The existing "Structure needs cleaning"
   match classifies that as `PCR_CHANGED`; `test/snosi-health-test.sh` has a
   case with the v262.2 lines.

Secure assembly on 262.2-1: `build-images.yml` run [44613355607](https://github.com/frostyard/snosi/actions/runs/44613355607) on main
(head `d8318d6f`, the merge of #1339, 2026-11-19). All 4 `secure-build` jobs
installed systemd 262.2-1 and passed. Each ran `bootc-pair.chroot` and secure
assembly, and `test/bootc-secure-artifact-test.sh` passed on the locally
assembled and on the policy-copied artifact before the promotion (`Validate
locally assembled secure artifact` runs before `Push immutable version tag`).
That run installed bootc 1.17.3, not the 1.17.4 pair pinned afterwards.

**NvPCR definitions in the forky initrd (2026-11-27, frostyard/snosi#1378):**

[Issue #1378](https://github.com/frostyard/snosi/issues/1378) records the
Forky lab boots of 2026-11-25: Snow `20261117162606` and Floe `20261117162644`.
In each boot, `systemd-tpm2-setup-early.service` logged
"Failed to initialize NvPCR index: Device not a stream" 4 times and exited 1.
`snosi-health` reported `unit_failed`.

Forky dracut 113 uses [`11systemd-pcrextend`](https://github.com/dracut-ng/dracut-ng/blob/113/modules.d/11systemd-pcrextend/module-setup.sh)
to install `/usr/lib/nvpcr/*.nvpcr` in the initrd. Trixie dracut 106 uses
`01systemd-pcrphase`, which does not install those definitions. The kernel
postinst builds the initramfs before `disable-nvpcr.chroot`, a
`FinalizeScript`, makes the rootfs masks. Those masks never reach the initrd.

`36-nvpcr-mask.conf` enables the `90snosi-nvpcr-mask` dracut module. For each
NvPCR definition in the initrd, the module links `etc/nvpcr/<name>.nvpcr`
to `/dev/null`. dracut 106 installs no definitions, so on Trixie the module
adds nothing. `validate_initrd_nvpcr_masks` in
`test/bootc-secure-artifact-test.sh` rejects a UKI if its initrd has an
NvPCR definition without a `/dev/null` mask. `build-images.yml` and
`forky-publish.yml` run this check before any push.

After merge, use the first `forky-publish.yml` publish run that includes
this change, or dispatch a publish run from `main`. Boot the resulting
Forky image in the lab. Make sure `systemd-tpm2-setup-early.service` does not
fail. Forky boot proof: pending.

## Credentials and rotation

The public positional interface is:

```text
assemble-uki.sh ROOTFS MOK_KEY MOK_CERT PCR_KEY PCR_CERT [PREVIOUS_PCR_CERT]
```

The optional dual-PCR mode additionally requires
`SNOSI_BOOTC_PREVIOUS_PCR_KEY`; the private key must match
`PREVIOUS_PCR_CERT`. The primary key remains the `.pcrpkey` value and both
signers produce four policy signatures. Private keys are read only from the
caller paths, never copied to the rootfs, OCI layer, labels, or diagnostic
output. Temporary files are private and removed on exit.

## Mandatory revalidation

Before changing the Frostyard bootc/libostree package, bootc upstream version,
the selected systemd/ukify family, chunkah, Buildah derivation, or the `/boot`
exclusion, run the full Task 1-3 rootfs proof and Task 5 artifact/negative
tests against a newly built rootfs. Treat any change to the hidden command,
digest equality, UKI sections, PCR signature shape, Type #2 BLS layout, or
signed systemd-boot output as a hard stop. Update this compatibility contract
only with replacement evidence; do not silently normalize the changed shape.

An upgrade of either package needs the revalidation above on the complete
pair. Either package can keep its companion after that revalidation; the pair
is the unit of evidence, not of change. Each suite has its own pair, contract
and fragment:

| Suite | Contract | Fragment |
| --- | --- | --- |
| trixie | `shared/bootc-secure/tree/usr/lib/snosi/bootc-secure.json` | `shared/packages/bootc/trixie.conf` |
| forky | `shared/bootc-secure/suite/forky/tree/usr/lib/snosi/bootc-secure.json` | `shared/packages/bootc/forky.conf` |

When the bootc of a suite changes, these fields move with it in one change:
`assembly.bootc_version`, `assembly.compatibility` and
`installer.minimum_versions.bootc` in the contract of that suite, and the bootc
selector in the fragment of that suite. The same change must update the
expected pins of that suite in `test/bootc-secure-static-test.sh`; a mismatch
between that file and the fragment fails the guard. Until revalidation passes,
the pin stays.
