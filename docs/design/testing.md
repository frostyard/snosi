# Testing framework

Decisions: [ADR-0001](../adr/0001-var-factory-state-outcome-maps.md),
[ADR-0002](../adr/0002-ship-no-enablement-symlinks-in-etc.md),
[ADR-0009](../adr/0009-snosi-env-var-classes.md), and
[ADR-0018](../adr/0018-remove-native-ab-and-nbc-lanes.md). The deleted
native QEMU harnesses and profiles belong in
[prototype history](../native-ab-prototype-history.md), not current test
instructions.

## Make gate

The root `Makefile` holds the make gate of core ADR-0043 and ADR-0044 (row
B4 of core's repository baseline, ADR-0071). It needs no root and no
credentials. `cosign-format-test.py` downloads the pinned Cosign through
`verified_download()`, so the gate needs the network and x86_64 Linux;
`mise install` provides the Node and ShellCheck releases that
`mise.toml` and `mise.lock` pin. The gate also needs `python3`.

`test/snow-app-folders-test.py` and `test/snow-desktop-defaults-test.py` use
`dconf compile` from `dconf-cli` and `glib-compile-schemas` and `gsettings`
from `libglib2.0-bin`. They read schema XML from
`/usr/share/glib-2.0/schemas`, supplied by `gnome-shell-common`,
`gsettings-desktop-schemas`, `libgtk-3-common` and `libgtk-4-common`. Use
GNOME 47 or later: strict compilation of Snow's schema override needs the
`org.gnome.desktop.interface` schema's `accent-color` key.

The app-folder test compiles Snow's defaults in a temporary directory, checks
the folder layout and the Bazaar and Calculator search-provider defaults, and
verifies that higher-priority folder and provider lists win. It does not start
GNOME, Bazaar, or either search provider, and it does not build Bazaar's caches
or prove live result availability or freshness.

The desktop-defaults test strict-compiles the override against the real GTK 3
and GTK 4 schemas, compiles the shared and per-suite dconf keyfiles for both
suites, and checks the single terminal shortcut, folders-first defaults and
higher-priority user shortcut and sort choices. It also checks that GTK 4
retains its stock `true` default without a redundant override. On first start,
Files copies the GTK 3 value into GTK 4; accounts that already opened Files
keep their stored GTK 4 value. The test also runs the Trixie Ptyxis build hook
on a launcher fixture and calls GLib app search via `gjs` to check its rank
against a Lodge fixture and its translated name. It does not start GNOME,
launch a terminal or perform the Files copy.

The separate live VM proof must record the new-account before/after behavior:
Bazaar store apps appear only after Bazaar's window has been opened once and
has finished loading, while Calculator answers work immediately. In the VM
proof, closing the window after about 2 seconds left search empty and loading
took about 19 seconds on Forky; wait for loading to finish rather than using a
fixed delay. Bazaar results are as old as the store's last refresh, so record
that refresh time when checking result age. The proof must also confirm that
store apps still appear after sign-out and restart without reopening Bazaar.
Those are live checks, not claims of the compiled fixture.

The Snow extension fixtures also use `gjs`, `glib-compile-schemas`, and
`msgfmt` and `msgunfmt` from `gettext`.

`test/snow-brew-completion.test.mjs` uses Bash with a stand-in for the
Debian completion loader to check the startup guards, lazy compatibility
fallback, and user precedence. It does not open a graphical terminal.

`test/snow-brew-zsh-completion.test.mjs` uses Zsh to check that the startup
fragment makes a symlinked completion visible to the user’s `compinit`.

`test/snow-flatpak-update-test.py` uses Debian/Ubuntu's `/usr/bin/python3`,
`flatpak`, `python3-gi` and `gir1.2-flatpak-1.0`. It tests opt-out and the
NetworkManager decision, and uses a disposable Flatpak remote and loopback
HTTP server to verify that a per-user app with a system-wide runtime updates
when only extra-data checksums, sizes and URLs change. A second app with the
same payload changes and a new network permission is held. Losing access to
the remote leaves both apps installed and the ordinary update can be retried.
Runtime-move cases install a platform with KDE-like context and bus policy,
its own extension, and a runtime-versioned extension of the app. They
verify app permissions still gate updates, USB declarations on a new
platform are held, and reordering bare context flags alone is not a
permission change. They check cleanup of a newly unused end-of-life
runtime, retention of a pinned one, and an update that succeeds despite a
filesystem refusal to remove its old runtime. They check that the old app
and runtime remain after a failed payload download or an OSTree space
reservation failure, and that a retry deploys the new commit. The non-root fixture
opens the system installation to test permission holds but uses a writable
view of its path for deployments. The non-admin system cases hold a move
before any operation starts when either the platform or an app extension
is missing. In each case the same account can retry successfully after
the missing dependency is installed.
A fixture injects the system helper's access-denied error for a new
runtime and checks the Bazaar notice; a disk
space error still fails without a notice. The end-of-life runtime case
queues a runtime update behind the app that prunes it. The test also
exercises logind responses for high-UID users and greeters,
unknown sessions, and notice deduplication. It does not start a graphical
session or exercise Polkit. See the [VM checklist](#automatic-flatpak-updates-vm-check).

`make verify` runs
`scripts/check-template.mjs` (the agent symlinks, the `docs/README.md` index,
the risk-path list and caller, the record files in `.memory/corrections/`
and the two hash-pinned copies of core scripts), `scripts/shellcheck.sh`
(ShellCheck `-S warning -x` over every tracked shell script found by extension
or shebang, outside `saved-unused/`; `validate.yml`'s shell-lint job runs the
same script, which fails when the running ShellCheck differs from the
`mise.toml` pin),
and `node --test test/*.test.mjs`. It runs the policy tests
`policy-as-code-test.py`, `risk-paths-test.py`, `pr-triage-dispatch-test.py`,
`build-workflow-permissions-test.py`, `workflow-pins-test.py`,
`forky-publish-workflow-test.py`, and `retirement-plan-test.py`. The fixture
suite includes `bootc-secure-forky-promotion-test.sh`, `snosi-stream-test.sh`,
`bootc-finalize-durable-guard-test.sh`, `snow-boot-menu-name-test.sh`,
`preset-vendor-pin-test.sh`, and `snow-greeter-branding-test.py`. `docs-firn-install-test.py` runs the
download-and-verify and USB-write blocks in `docs/installing.md` with
simulated downloads, signature results, and disk writes. The gate also runs `cosign-format-test.py`
and `docs-bootc-switch-test.py`. The latter requires every documented
`bootc switch` command to be the 2nd step of an `&&` chain: a strict-policy
Podman pull, then a switch of the same image with `--transport containers-storage`,
then optionally `systemctl reboot`. The chain must be the last command of its
code block so it fails closed as `bootc-update-stage` does. The gate does not
change the checkout. `workflow-pins-test.py` enforces core ADR-0021 for every
workflow in `.github/workflows/`: a 40-character commit SHA with a `# vX.Y.Z`
or `# vX.Y` release comment on each remote action and 1 SHA for each
OWNER/REPO across all workflows (core ADR-0090), one top-level `permissions:` of `{}` or
read-only grants, and `persist-credentials: false` on each `actions/checkout`
step. `validate.yml` and `nightly-compliance.yml` also run it. It compares
OWNER/REPO in lower case, as GitHub does. It also checks the wiring of the
online tag check: `scripts/check-action-pin-tags.sh` matches its sha256 pin
(a copy of core ADR-0090's script), `action-pin-tags.yml` runs it on pull
requests that change a workflow, `nightly-compliance.yml` calls that workflow,
and neither the Makefile, `ci.yml` nor `validate.yml` runs it.
`test/bls-gc-retirement.test.mjs` checks the base, Snow and Floe source trees
for the retired boot cleanup script, service and preset, and checks that base
postinstall no longer manages the unit. It does not build an image.
`make check` is the same gate. `make ci` adds
`scripts/check-corrections.mjs --base BASE`, which fails when a pull request
edits or removes an existing corrections line. `.github/workflows/ci.yml`
(job `verify`) runs `make ci` with the pull request or merge-group base.
`scripts/check-template.mjs`, `scripts/check-corrections.mjs`,
`scripts/lib/risk-paths.mjs` and `test/check-template.test.mjs` are copies
from bketelsen/agentic-template: copy them again, never edit them by hand.

The repository's own `test/docs-claims.test.mjs` checks that `AGENTS.md`
counts the system policy's Frostyard scopes correctly, that every plan file
(except `docs/plans/TEMPLATE.md`) has one of the template's status words as
the first non-blank line immediately after its H1 and each plan index status
uses the same complete word,
that each ADR index status marker equals the first word of its ADR's
`**Status:**` line (a Proposed ADR must
have a marker), and that the "Current Sysexts" table of
`docs/design/sysexts.md` has exactly 1 row for each `Format=sysext` image in
`mkosi.images/`. It reads `Format=` from `mkosi.conf` and sorted
`mkosi.conf.d/*.conf` files and fails on any image directory it cannot
classify. It does not check the rest of a status justification, or that a
status is historically true.

The make gate does not replace `validate.yml`, which still runs the fixture
suites below.

## Test registry and static gates

`test/registry.tsv` records direct workflow references (`ci`), tests invoked
by another test (`nested`), helpers, and known CI gaps (`unwired`).
`test/test-registry-test.sh` runs in `validate.yml` and checks direct
references; it does not follow calls through Make targets. The
`debian-leftovers-test.py` fixture runs in both `make verify` (and thus
`make ci`) and `validate.yml`, which names the test directly. It runs the
Snow finalizer against a scratch tree and checks both Mozc autostart masks
in the Snow extra tree. It does not start a GNOME session.
Three tests remain `unwired`: `bootc-migration-test.sh` and
`bootc-update-test.sh`, which need image references, and
`dps-luks-cleanup-test.sh`, which needs root. The shared
`scripts/shellcheck.sh` discovers scripts by extension and shebang.
Runtime `/etc` deletion, `RequiredBy=`, `Upholds=`, publication, sysext and profile
dependency guards have fixture suites.
`test/preset-vendor-pin-test.sh` runs in `validate.yml`
(`publication-guard-tests`) and `make verify`. It requires `PresetVendor=no`
in `[Content]` of the main image and each non-overlay subimage, and
rejects other values in tracked `.conf` files. Fixtures reject a missing,
misplaced or `auto` setting. This keeps build-time preset links in `/etc`
for the enablement manifest and first-boot parity even with systemd v263.
`check-user-tmpfiles-guard.sh` rejects tracked paths at or under
`usr/lib/user-tmpfiles.d`, which `systemd-tmpfiles --user` never reads, and
tracked rules under any `user-tmpfiles.d/` that name `.config/containers`.
It checks source paths and rule contents, not target mappings, build output
or package files. `test/user-tmpfiles-guard-test.sh` covers valid directories,
invalid paths and symlinks, the exact retired rule restored or moved, Git
failures, and the real repository without an override. Both run in
`validate.yml`; the retired rule must not move to a valid user directory,
because a per-user policy would hide the system policy's signature checks
and future changes ([#1265](https://github.com/frostyard/snosi/issues/1265),
[policy-scope plan, Phase 3](../plans/2026-10-29-container-policy-scope-plan.md#phase-3--retire-rootless-provisioning-done)).

`test/no-nbc-test.sh` rejects `frostyard-nbc` in tracked mkosi configs and
base `nbc-update-download` units; installed-image tier 2 checks the package
and binary are absent. `test/check-no-nbc-package-test.sh` fixtures the
dpkg-status gate that blocks OCI publication when `frostyard-nbc` is installed.
`test/updex-timer-guard-test.sh` fixtures the `updex-timer.finalize` build
guard (updex's update timer and `updex-suite-switch.service` must ship and be
in the enablement manifest), its composition wiring and the base preset lines.
`test/system-image-socket-test.sh` checks the units, polkit actions and updex
build guard of `org.frostyard.SystemImage` (ADR-0054). It does not start the
socket or ask polkit: that needs a booted image.
`test/snosi-health-timer-guard-test.sh` does the same for
`snosi-health-timer.finalize` (the timer, the service, `/usr/bin/snosi-health`
and the manifest entry). `test/snosi-health-test.sh` drives the collector
(ADR-0029) with PATH stubs for `journalctl`, `systemctl` and `bootc` and the
paired test hooks: fixture journals, unit states, `bootc status`,
`update-check` and `last-run.json` files, valid and forged library entries.
Every reportable record validates against the vendored core `v1.json`
(sha256 pinned) through `test/lib/json_schema_subset.py`; no message, path,
username, unit instance or boot ID reaches `problems.json`; it also checks
modes, the cursor, the boot-scoped counts, pruning, the static unit
contract, user-UID entries that S5 must ignore, carried updex entries,
S6 EROFS interruptions versus storage damage (including an unrelated loop
device and an unattributed overlayfs digest mismatch), legacy false-record
cleanup,
same-second and out-of-order journal entries, and the commit transaction: a
stop before `COMMIT`, after it, or after each rename (a test-only fault
hook), after which the next run gives the same problems as a run with no
stop. `test/snosi-health-report-test.sh` drives Floe's sender (ADR-0030) against a
fake intake on 127.0.0.1 inside a scratch root: consent on and off, dry run,
the daily limit and the weekly count, the answer handling, `install_age` and
`channel`, the motd line, the collector's dispatch and `--validate`.
`test/coredump-guard-test.sh` fixtures `coredump.finalize`
(`Storage=none`, `ProcessSizeMax`, `%d` and `%F`, `fs.suid_dumpable`, libdw
and libelf). `test/bootc-container-policy-test.sh` pins 1 stager
`error_class` case for each class. `test/bootc-update-held-rollback-test.sh`
stubs bootc and Podman to check that a pulled rollback digest is recorded
as `held-rollback` without package capture or staging.
`test/bootc-update-timer-preset-test.sh` uses `systemctl --root` with the
shipped base presets and a stand-in upstream bootc timer to check that
`timers.target` pulls in the stage-only timer and leaves the upstream
fetch/apply timer disabled. It does not run either timer.
`test/bootc-bootloader-reconcile-test.sh` tests fallback ESP discovery on
flat and nested `lsblk` JSON, with an ESP on another disk. Mounts and
signature checks are stubbed.
`test/sysext-postoutput-test.sh` compares fixture output basenames for both
suites with the shipped transfer patterns and checks each transfer's source
directory and current symlink setting. It does not fetch or install a sysext.
`test/snosi-stream-test.sh` drives `snosi-stream` (ADR-0042) with
PATH stubs for deployment commands and a fixture os-release
behind the paired hook `SNOSI_STREAM_TEST_HOOKS=1`, and proves the pairing:
hooks=1 without `SNOSI_STREAM_OS_RELEASE` exits 2 before the root check, and
the os-release alone leaves the root check in force (ADR-0009 class 3). It
covers the usage errors, the product and bootc-managed guards, the status
mode, a target that is already followed (unlocked: exit 0; locked: exit 1 with
`bootc-update-stage.service` as the repair), a queued rollback, a spec or a
queued rollback that appears under the lock (the re-read decides again), the
exact argv order of the strict-policy pull and the local-tag check, the locked
staging with its digest and `downloadOnly` checks, the rollback branch, a
failed pull or switch, and a held `update-stage.lock`. A failed `bootc switch`
reads `bootc status` again and exits 1 with no retry, no unlock and no reboot
([#1386](https://github.com/frostyard/snosi/issues/1386)): with nothing staged
it names the followed reference and says a retry is safe; with a download-only
deployment staged it names `bootc-update-stage.service` as the repair; with an
unlocked deployment staged it reports that a deployment is staged that is not
download-only and applies at the next reboot, without attributing its origin;
and when the status read fails it says the state is unknown. It also pins the
command's source: one `readonly BOOTC_POLICY=` line, no `--policy` and no
`POLICY:-`. In the rollback branch it checks full sync before the device
flush, and both before completion output or reboot. It covers a missing or
invalid boot identity and a failed sync. The stub test does not exercise a
real boot device ([ADR-0083](../adr/0083-flush-the-boot-partition-after-a-stream-rollback.md)).
`test/bootc-finalize-durable-guard-test.sh` exercises the build guard against
fixture trees, including rejection of a missing bootc hold unit or a missing
`Wants=` dependency on it. It checks the vendor drop-in directives and
profile wiring for all four bootc products
([ADR-0072](../adr/0072-flush-bootc-deployment-writes.md)). It does not prove
disk durability or systemd shutdown ordering.
`test/ghostty-terminfo-test.sh` checks that base compiles the shipped
`xterm-ghostty` terminfo (Debian ships only `ghostty`) into `/usr/share/terminfo`.
`test/firn-catalog-test.sh` checks the
bootc-only four-product catalog. `test/core-flatpaks-test.sh` pins the
`flatpaks/` core Flatpak sets and their `org.frostyard.core-flatpaks` label:
file shapes, the product mapping, label encoding, the image check, that
every packaging lane passes and checks the
label, and the on-disk copy each product composition installs and checks.
`test/retirement-plan-test.py` pins ADR-0018's documentation, Snowfield's
untested/waived status, historical status markers and the no-R2-deletion
boundary; it never accesses R2. It runs in `make verify` as well as its
existing `validate.yml` step.
`test/firn-installer-iso-test.sh --static` checks Firn's Forky sandbox and the
exact `Packages=frostyard-firn=0.16.0` and `Packages=frostyard-firn-gui=0.16.0`
pins. It rejects competing selectors in the root `mkosi.conf`, the profile's
`mkosi.conf`, and the shared installer fragment, and forbids installer-local
`mkosi.conf.d` paths. It checks that the ISO runs `firn-gui --kiosk` under cage,
ships the tools for the offered filesystems (ext4, btrfs, xfs and the FAT ESP),
and replaces build-time SSH host keys with keys generated at boot. It also
checks the boot-entry contract of
[ADR-0022](../adr/0022-installer-graphical-and-console-boot-entries.md) and
[ADR-0052](../adr/0052-start-the-graphical-installer-by-default.md): graphical first and timed default,
each tty1 frontend wanted only by its target,
and a condition-free `firn-gui.service` that hands tty1 to the TUI on clean
exit, no display, or exhausted retries. It also checks that the tty1 and
serial TUI units retry failed exits with a start limit, never relaunch on a
clean exit, and send both clean exits and exhausted retries to a unit that
prints reboot instructions on the same console.
The guard checks `Environment=LP_NUM_THREADS=0` in the graphical unit's
only `[Service]` section without reassignments, resets, unsets or
environment files. It forbids unit-specific, dash-prefix and all-service
drop-in paths in the installer tree and profile. The environment setting
disables llvmpipe workers to avoid a race with virtio-gpu frame copies; the
static check does not test rendering. The `s` entry opts into speech with
`firn.speech=1`. The guard checks that it reuses the graphical target and
has the live speech packages, including Xwayland. It also checks for `lvm2`,
the sole allowed `lvmlocal.conf` override, the `blk-availability.service`
mask, and no `mdadm` package entry. The postinst uses `lvmconfig` to check
the effective values, verifies that the shutdown service is masked and
rejects other direct deactivation commands in shipped units. It checks for
`pvs` and `vgchange` and rejects an installed `mdadm` even if a dependency
pulled it in.
Launcher fixtures check that only the speech route runs its launcher under
Cage inside `dbus-run-session`. They check the AT-SPI `ScreenReaderEnabled`
flag, X11 for both Orca and Firn in that route, Orca's key-echo setting
in a nondefault `XDG_DATA_HOME` before Orca starts, and
`FIRN_SCREEN_READER=1` for the Firn child only.
The ordinary route retains Wayland. The fixtures also check audio startup
order, inherited descriptor cleanup, and that a stubborn dispatcher cannot
hold up Cage exit. The restart test in `test/firn-installer-session-test.py`
runs the real supervisor with a fake Cage that also plays Firn's side of the
socket exchange. It checks the US default, the switch to `de:nodeadkeys`,
a normal return to US and a US retry when the new session fails before it
is ready. It checks that dummy
wizard state reaches the replacement process without entering captured
logs, and that each Cage gets a fresh runtime directory which is removed
on exit. These fixtures do not exercise real key events, rendering, audible
speech, or LVM behavior on real disks. Prove account sign-in and US disk
unlock and MokManager entry on the combined ISO separately.
The removed native install live mode is not a bootc proof.
`test/firn-gui-scope-test.sh` keeps `frostyard-firn-gui`, Firn's
disk-erasing graphical installer, on the ISO: outside `shared/firn-installer/`
and `mkosi.profiles/firn-installer`, no mkosi package setting (first or
continuation line, any tracked `*.conf` or `Include=` target) or build script
may name it, and no other config may include the installer fragments.
`test/gdm-autologin-scope-test.sh` keeps GDM from logging in a user that no
shipped image creates: outside `docs/`, `.memory/`, `saved-unused/` and
`test/`, no tracked file or build script may name a GDM automatic or timed
login key (`AutomaticLogin`, `TimedLogin`) on a line that is not a comment,
with or without an `=`. The retired live-ISO
`shared/snow/tree/etc/gdm3/daemon.conf` set `AutomaticLogin=snow`; the Firn
installer creates the only user an installed system has.
`test/snow-greeter-branding-test.py` checks that the Snow wordmark uses SVG
outlines and that the Snow image finalizer changes only GDM's factory logo.
It also checks that the administrator's logo, including an explicitly empty
one, wins. To check Debian's actual startup layout, pass `--gdm-root` with
an extracted `gdm3` package for each suite and run with `dconf-cli` available.
This mode uses `dconf compile` against the package's keyfiles and locks,
following the links and directory used by GDM's `generate-config` script.
`test/snow-avatar-test.py` applies Snow's skeleton overlay, then uses Firn's
first-boot tmpfiles rule to verify that a new home receives its own snowflake
and that populated homes keep their avatar state. Pass `--desktop-base-deb`
for each suite to use Debian's packaged skeleton instead of the fixture.
`test/modemmanager-preset-test.sh` uses real `systemctl --root` preset-all
fixtures to prove Snow and Snowfield enable ModemManager and recreate the
D-Bus alias, while base, Floe and Sundog keep it disabled and a host mask wins.
It also checks the Snow composition and package list, plus the manifest entries
that first boot and preset reconciliation consume; live modem and VM evidence
stay in the separate VM suites.
`test/snow-scanner-preset-test.py` exercises the scanner socket preset and
manual enablement with `systemctl --root` for all four product preset trees
on both suites. The first-boot guest test checks for a disabled scanner
socket and no listener on TCP 6566 on each product.
`test/xfs-healer-preset-test.sh` keeps the root instance of forky's
`xfs_healer@.service` disabled
([#1326](https://github.com/frostyard/snosi/issues/1326)): its
`ExecCondition` exits 255 on the composefs overlay root, so the unit fails at
every boot. The line lives in its own base file, `07-xfs-healer.preset`,
because the product trees (`shared/snow/tree`, `shared/floe/tree`) replace
base's `03-core.preset`. The test composes the preset directory as the build
does (base, then each `shared/*/tree` with presets, file over file), runs
`systemctl --root ... preset-all` on a scratch root with Debian's `enable *`
and stub units, and checks that `xfs_healer_start.service` stays enabled. Two
control runs make it fail on purpose: no snosi presets, and a product tree file
that replaces a base file with the line.
`test/snow-gnome-extensions.test.mjs` runs Snow's build guard from the
make gate and `validate.yml`, with compiled factory defaults and extension
metadata fixtures for Trixie and Forky. It also checks that the guard names a
missing extension or Shell major. The fixtures need no image build and do not
resolve current APT candidates.
`test/snow-gsconnect-test.py` drives the package patcher and runs the actual GJS
gate on a private session bus with a Shell stub and a Unix-domain socket
listener. It checks delayed setting visibility after Shell activation, no
listener while waiting, and no startup if the settings never agree or Shell
deactivates during the wait. It also covers closure on opt-out or Shell exit,
lock keep-alive, no cold start while locked, and unreadable lock state. It
does not test the real GSConnect daemon, desktop activation or pairing.

On both Debian suites, boot fresh and upgraded Snow accounts with no prior
GSConnect opt-in. Before enabling, verify no daemon or GSConnect-owned TCP or UDP
socket after sign-in, opening Files, following SMS/telephone links, requesting
Mobile Settings, and a direct session-bus activation request. Enable GSConnect
and pair with a KDE Connect phone on the same network. Repeat enablement from
both the command line and the tile, including under disk load, and check that
the daemon actually starts. Switch off the tile,
disable the extension, and repeat with the global extensions switch: verify
the listener closes each time and a subsequent activation request stays off.
With a paired phone, lock and unlock with keep-alive both on and off, and
verify the listeners stay open only when keep-alive is on.
Check a user copy separately; do not report the image guard as controlling it.
`test/snow-extension-build.test.mjs` verifies that the Logo Menu build
installs a freshly compiled local schema from the archive XML and compiles
the archive's `po/*.po` files into the extension's locale tree.
`test/igloo-terminal.test.mjs` checks Forky's compiled Igloo default,
unchanged menu code, and Ptyxis compatibility alias. Neither test runs a
GNOME session. In a desktop smoke test on both suites, open **All Apps** from
the snowflake to reach GNOME's app grid and check **Terminal** opens the suite's
default terminal.
`test/system-monitor-launcher-test.sh` keeps GNOME System Monitor installed
and its legacy helper working even though it is no longer a Logo Menu entry:
`shared/packages/snow/mkosi.conf` must install `gnome-system-monitor` (no
`RemovePackages=` may name it), `/usr/libexec/missioncenter-helper` must exec
`/usr/bin/gnome-system-monitor` and call no Flatpak, and outside `docs/`,
`.memory/`, `test/` and `*.md` no tracked file may name the removed
`io.missioncenter.MissionCenter` Flatpak.
`test/snow-gtk-theme-test.py` guards the Snow GTK theme
([ADR-0034](../adr/0034-snow-gtk-theme.md),
[ADR-0048](../adr/0048-let-libadwaita-follow-the-desktop-style.md),
[ADR-0068](../adr/0068-restore-snow-blue-in-forky-dark-style.md)). It checks the
sha256 pin of `test/fixtures/frostyard-design/colors.css`, the byte copy of
core's design tokens. Every hex or `rgb()` colour in the checked stylesheets
must be one of those tokens; only the alpha may differ. Trixie must keep the
inert import target and ship no GTK 4 user stylesheet in skel. Forky must
seed only the one-line import and keep every override inside the
normal-contrast dark query, with no accent definitions. The gschema override
must name `Snow` and the dark scheme, and its font must have its package in
the Snow package list.
On trixie, `Snow-light` must import GTK's light stylesheet and Snow's GTK 3 one.
The test runs the `snow-gtk-style` program from start to stop signal against a
stand-in for GSettings and dconf's service: the theme at the start, after each
style change or administrator's lock and after the stop. The program must keep
the session's dconf profile and write only its own database. The test also checks
the database order of the `user` profile, the unit's ordering, the mode and
`python3-gi` in the shared Snow package list. Forky must import GTK's own stylesheet and
ship no part of the service
([ADR-0049](../adr/0049-switch-the-gtk-theme-with-the-desktop-style.md)). Real
dconf, systemd and GTK were checked in a VM, not in CI.
It checks GTK 3 flat-button backdrop transparency. The day/night wallpaper
must be the current output of
`artwork/wallpaper/generate_snow_wallpaper.py --check`, paint only tokens
(a named colour such as `white` fails), and be the pair that `snow.xml`,
`picture-uri` and `picture-uri-dark` name. The palette, cascade and
wallpaper paint checks also run on bad fixtures. The test needs no GTK and
checks the Forky media query's structure, not GTK's parser or rendering. The
original stylesheets were parsed with GTK 3.24 and 4.18 and rendered through
Broadway, and the wallpapers were loaded through GdkPixbuf; CI does not repeat
that. For visual evidence of the Forky palette, exercise the native apps in
light, dark and high contrast and switch styles while windows are open.

`test/snow-flatpak-gtk-themes-test.sh` uses real tmpfiles and disposable
Flatpak installations. It checks that an existing architecture directory
survives boot setup, and compares `list`, `update`, `repair`, `uninstall
--unused` and `uninstall --all` with no links, working links and dangling
links. Run it as root; `--sandbox` additionally exercises actual extension
mounts in both user and system app sandboxes (including theme precedence)
with a C compiler and working bubblewrap. Neither mode runs LibreOffice or
checks pixels ([ADR-0069](../adr/0069-provide-stock-gtk-3-fallbacks-in-flatpak.md)).
For visual acceptance on both Trixie and Forky, boot the candidate as a fresh
user and upgrade an existing installation with LibreOffice already installed. In each, restart Flathub LibreOffice in Dark
and Light and capture the Writer toolbar in each style. Check both system
and user app installations, a second GTK 3 Flatpak (GIMP with its system
theme selected), native GTK 3 (for example `remote-viewer` from the Incus
sysext), and native GTK 4 without libadwaita (ChairLift). Check that a user or
administrator choice of another GTK theme still takes precedence, and that
launching the apps does not write `gtk-theme`, `color-scheme`, or any Flatpak override. If testing an
upgrade, also check an ordinary Flatpak update and that the extra
aliases are no longer mounted after bootc rollback.

`test/grd-no-tpm-access-test.sh` keeps the gnome-remote-desktop daemons off the
TPM: in any tracked `gnome-remote-desktop*.service.d/` drop-in or
`gnome-remote-desktop*.service` unit, and in any tracked `sysusers.d/*.conf`,
no non-comment line may name `SupplementaryGroups` with a word that decodes
to `tss` (the value uses systemd's own rules, so quotes do not hide it, C
escapes such as `\x74ss` decode, and a line that ends with a `\` is joined
to the lines after it as systemd joins them), or be
`m gnome-remote-desktop tss` in any quoting or escaping. PR #1141 added that
access, and 48.1 seals the RDP credentials with `Esys_ContextSave` and
restores them with `Esys_ContextLoad`, which a reboot's TPM Reset invalidates
([#1131](https://github.com/frostyard/snosi/issues/1131));
PR #1191 removed it, and the daemons use the GKeyFile backend without a TPM.
`test/grd-state-test.py` pins Snow's three directory-only tmpfiles rules and
the leaf's `/var` outcome ([ADR-0085](../adr/0085-create-remote-desktop-state-before-startup.md)).
A non-root scratch-root run checks directory modes and that an existing file
survives; it does not start either daemon.
`test/frostyard-apt-image-component-test.sh` keeps the Frostyard `image` APT
component (core ADR-0059) in the build sandbox only: `frostyard.sources` must
list exactly `main image`, and no other tracked APT source may name
`repository.frostyard.org`; its `--live IMAGE_REF` mode (root, podman, network;
run by `mechanics-build`) runs `apt-get update --error-on=any` with that source
and rejects any `W:` or `E:` line.

`build-installer-iso.yml` boots each candidate ISO before promotion.
`test/native-iso-boot-smoke-test.sh` boots the default entry with no display
and waits for firn on the serial console.
`test/firn-installer-ui-boot-test.sh` then boots the same bytes four
times. It selects GRUB entries by hotkey through the QEMU monitor and reaches
the guest over SSH with an SMBIOS `ssh.authorized_keys.root` credential, so
the ISO is not modified. The legs are the console entry, the graphical entry
on virtio-vga followed by a Quit that must hand tty1 to the TUI, the graphical
entry from the USB-stick (ESP) layout on std VGA, and the graphical entry
with no display, which must fall back to the TUI at once. Each leg also
waits for GRUB's loading message on serial (snosi#1097). It saves
screenshots and prints guest memory use. Both tests boot with 6 GiB, because
the all-in-RAM rootfs is a tmpfs capped at half of RAM and the ISO needs about
4.5 GiB before speech was added. Every entry now unpacks the larger live
rootfs, so 4.5 GiB machines should no longer boot any entry. Allow at least
6 GiB for boot checks.

`test/iso-publication-pipeline-test.sh` rehearses the retained Firn ISO
publisher in a local `isos/native/v1/` namespace with an ephemeral OpenPGP
key and `test/lib/range-http-server.py`. It verifies two independent HTTP
ranges, rejects ignored Range and tampered candidates, checks the served
signed index and tests second-promotion history. It does not write R2.
`test/iso-retention-test.sh` builds a signed local namespace and checks
that `retention.sh` deletes only installer ISOs outside the keep window,
keeps the archived index of every version whose ISO it does not delete,
honours the grace period and the `--max-delete` cap, and deletes nothing
when the live index is missing, tampered or ambiguous (ADR-0036). It
replays the scenario through rclone's local backend when rclone is present.
`test/bootc-secure-docs-test.sh` guards the normative secure operations
runbook; `test/bootc-secure-artifact-test.sh --fixtures` covers the
Issue 517 GPT-auto udev-rule check, the initrd NvPCR mask check (#1378),
the sealed `lockdown=integrity` command-line check (ADR-0027) and the
per-product `splash quiet` check (ADR-0033).
`test/bootc-secure-artifact-negative-test.sh --fixtures` checks that the
validator rejects missing or incorrect NvPCR masks.
`test/check-forky-systemd-test.sh`
exercises the Forky sentinel and its four systemd recheck obligations.

### Suite isolation

`test/suite-isolation-test.sh` runs in the `mkosi-config-sanity` job of
`validate.yml` with the pinned mkosi and no root
([ADR-0037](../adr/0037-build-forky-as-a-second-suite.md)). It checks that
every suite fragment starts with `[Match]` and matches only its own
`Release=`, that the resolved trixie summary of every profile and of the
default build is identical when every forky fragment is cut down to its
`[Match]` section, and that the forky summary of each OCI product (Floe,
Snow, Snowfield, Sundog) carries the forky sandbox and extra trees after the
trixie ones and no package that a trixie-matched fragment names, and that
the forky default (sysext) build has no image that `mkosi.conf.d/trixie.conf`
adds, such as `sunshine`. Both suite summaries check the scope of the
polkit socket wants link, the shared alternatives postinst, and the Docker
and Tailscale revision bump. Each of its Python helpers runs through
`run_verdicts`, which fails closed: a helper that stops early (an exception or
malformed summary JSON), reports a verdict count that differs from its lines,
gives fewer verdicts than the minimum, or exits nonzero without a failed
verdict is a recorded failure, and self-checks prove each case.
`test/forky-known-gaps-test.sh`
exercises `shared/suite/forky/classify-build.sh` with fixture logs, including
a known gap beside an unknown apt error, which must fail.
`test/forky-sysext-names-test.sh` exercises
`shared/suite/forky/check-sysext-names.sh`, the forky mechanics sysext name
check, with fixture output directories: a complete set passes (the
unversioned copy, the `<id>` symlink and the manifests are not checked), and a
`_12_` file beside `_14_` files, a `_13_` file, a missing expected sysext, a
sysext the forky configuration does not build, 2 files for 1 sysext and a
malformed name each fail.

`test/sysext-build-inputs-test.py` holds the `paths` list of `build.yml` to the
files that a sysext build reads
([ADR-0066](../adr/0066-build-only-what-a-change-needs-in-ci.md)). It starts
from the root `mkosi.*` files and the jobs of `build.yml` and follows every
`shared/`, `scripts/` and `mkosi.images/` path that they name. It fails for a
file that no entry matches, for an entry that no input needs, and when a file
that only images read would start a build. It cannot see a path that a script
puts together at run time. `test/recompress-new-sysexts-test.sh` runs
`scripts/recompress-new-sysexts.sh` with the real curl and zstd against a
`file://` repository. `test/build-workflow-permissions-test.py` holds
`test-forky` to the steps of `build-forky` and the recompression to its place
directly before the publish.

`test/forky-publish-workflow-test.py` holds `forky-publish.yml` to
[ADR-0038](../adr/0038-publish-signed-forky-test-images.md) and
[ADR-0039](../adr/0039-publish-forky-test-images-of-every-product.md): the
required `profile` choice input with exactly the 4 products, a `select` job
(main gate, no token, action or secret) whose fixed table equals
the `secure-build` matrix and that outputs exactly 1 entry on a dispatch and all
4 on an automatic run, and fails on any other profile (the self-test runs the
select script), no `inputs.` reference outside a fixed list of lines (step
`env:` and job conditions),
the triggers of
[ADR-0050](../adr/0050-publish-forky-images-automatically.md) with a push filter
that ignores no path that starts `build-images.yml`, main only in `native-build`, `SNOSI_BOOTC_SECURE_SUITE: forky` for the job, no
`latest`, R2, release or artifact step, `mkosi --release forky`, the
`forky-<version>` tag on every push and verification, the suite passed through
each `sudo` call of a suite-aware script, and the step list and action pins of
`build-images.yml` `secure-build` minus the omitted steps, with registry login
and the ancestry check before the immutable push, and the move of `:forky`
and hold trace in the place of the move of `latest`. The push and the checks
after it require the ancestry check's eligibility output and the default
success gate. Shared steps outside the test's short list of forky-specific
steps must otherwise be byte-identical. For
[ADR-0040](../adr/0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md)
it also checks the boolean `promote` input (default false) and the
`source_tag` input, the refusal of a `source_tag` without `promote` in
`select`, the skipped publish job and the `forky-promote` job on promote
only, its `contents: read` and `packages: write` permissions (no `id-token`,
no `attestations`), inputs only through `env:`, the `^forky-[0-9]{14}$`
check, the order plan summary, signature, version check and move, the move
as its only registry write, and no `latest` in its steps. It also holds the
`concurrency:` block of each writing job: 1 group made of the workflow and the
product, the same for publish and promote, with `cancel-in-progress: false`
([ADR-0041](../adr/0041-queue-forky-publish-dispatches-per-product-and-mode.md),
ADR-0051),
the replaceable pending slot for fresh automatic runs, `queue: max` for
writing jobs, `fail-fast: false`, `max-parallel: 2` and the build time limits.
The pre-push guard is exercised with a real Git commit graph and stub registry
and GitHub responses: advancing while main moves, refreshing the same source,
skipping older and unrelated commits, reruns after rollback, and failing closed
on unreadable registry or Git state ([ADR-0076](../adr/0076-advance-forky-without-waiting-for-main.md)).
Signing-key removal and the final disk-space report still run on failure.
The test holds the
`forky-freshness` job of `nightly-compliance.yml` to its text and runs
`check-forky-freshness.sh` against recorded answers: a rerun of an old run, a
second page of runs, a run that failed for 1 product, historical runs in which main moved
on, a move back today, a dispatch that moved nothing, a promotion from
before ADR-0051, a hold. The scripts that
write the run summaries run for each reason why `:forky` stays.
Its self-test mutates the workflow and requires each mutation to fail; the
mutations include an accumulating automatic queue, a group without the
product, separate groups for publish and promote, a push without the registry
guard and `cancel-in-progress: true`. It also checks that in
`build-images.yml` the steps from the immutable push through `latest` promotion use
Actions' default success gate, with validation and attestation before
promotion ([ADR-0045](../adr/0045-sign-sbom-before-promoting-latest.md)).
This is a static check, not a publication run.
`test/bootc-secure-forky-promotion-test.sh` runs `promote-forky-image.sh`
with a fake `skopeo`: it refuses every suite but forky, an invalid image or
digest and a bad auth file before any registry call, fails when `:forky`
resolves to another digest after the copy, and on success copies only to
`:forky`. The suite helpers of
`shared/bootc-secure/compatibility.sh` are covered by
`test/bootc-secure-static-test.sh`, and their use by the fixture suites of the
push, promotion, publication, packaging and artifact helpers.

## Bootc installation and update tests

`just test-install` runs `test/bootc-install-test.sh` against a selected
image in QEMU/KVM: load OCI, install to a virtual disk, boot it, connect via
SSH, and execute `test/tests/01-installation.sh` through
`05-firstboot-presets.sh`. The tiers check installation, service health,
sysexts, smoke behavior and first-boot preset parity against
`/usr/share/snosi/enablement-manifest.txt`. It requires privileged Podman,
loop/mount access, QEMU/KVM and OVMF; `test-install.yml` runs it manually
after verifying the selected image's Cosign signature. `just run-qemu`
uses `test/run-qemu.sh` for interactive bootc mechanics.

`test/bootc-update-test.sh` stages successive OCI references in a QEMU
guest and checks booted/staged/rollback deployment continuity. Its
`test/update-tests/persistence-write.sh` and `persistence-verify.sh`
fixtures cover `/var`, `/etc`, identity and workload markers across update
and optional rollback. A local containers-storage transfer mode mirrors
the shipped Podman-first updater. This is not a secure Firn install or
signed production lifecycle run. `test/lib/vm.sh` provides shared bootc
disk/VM helpers; `test/lib/secure-vm.sh` supports the secure feasibility
fixtures. Optional bcvk is only a local insecure-firmware mechanics aid,
not Secure Boot proof.

## Snow SSH default

`test/snow-ssh-default-test.py` uses a scratch root with the four product
compositions' preset trees and Debian SSH unit install sections. It checks
first-boot preset results, installer-key detection, the migration override
and the enable-only preset behavior. It does not boot a guest or verify
sign-in. The Snow build also checks the actual image's enablement manifest
and remaining links. See [ADR-0081](../adr/0081-leave-ssh-off-on-new-snow-installs.md).

Before merging, validate the candidate against the published image for each
suite (Trixie and Forky), with the published Firn ISO:

- Use the console on a new keyless Snow install. Check for no TCP listener
  on port 22, then repeat after reboot and an OS update. Include Snowfield
  as the second consumer of the Snow composition.
- Install with only a root key and then with only a local user key. Check
  real key sign-in on the first boot, then after a reboot. Interrupt a keyed
  install's first boot before machine-ID commit and check sign-in on retry.
- On a keyless install, use Settings → System → Secure Shell to turn SSH on.
  Check a real password sign-in, reboot, update and roll back to the
  deployment on which SSH was turned on. Turn SSH off again and check port 22.
- Install from the currently published image, once with its default SSH
  state and once after disabling both units. Update both to the candidate,
  roll back and update again, checking unit state and port 22 at each hop.
  Include a machine with only the legacy reconciliation records in `/var`.
- Cross the old enablement-model boundary with SSH active on the older
  deployment. Check the `migration` marker and SSH access after the migration
  reboot. Check that the normal keyed VM harness and the himmelblau feature
  setup still work; the Firn ISO's own SSH is not the installed system's SSH.
- Spot-check that Floe and Sundog retain their previous defaults.

## Snow Files video and PDF thumbnail validation

`test/snow-files-thumbnails.test.mjs` runs the repository-level contract: the
small Debian packages are selected, no native document viewer is selected, the
MIME provider is bound to the bounded workers, successful decodes publish a
file, failed decodes publish nothing, and oversized files never start either
decoder. The image post-install hook repeats the payload check during a real
build.

The static check is not a rendered-preview result. Before labelling a build,
run Snow (not only Snowfield) on both Trixie and Forky with networking
available for the normal desktop session and then repeat the local-folder
checks with an updated account and a newly created account. Clear
`~/.cache/thumbnails` for the new account. For the updated account, browse the
samples before updating, retain the existing cache across the update, and check
that the newly installed providers render the same files without a manual
cache reset. Open Files and place a valid MP4, MOV, WebM and PDF in the same
local folder as a PNG and JPEG. All six files
must show content previews rather than generic or application icons. Space
must still open the existing Sushi preview.

Add a zero-length or otherwise broken file of each handled type plus sparse
inputs just above the documented 1 GiB video and 128 MiB PDF limits. Each must
stay a plain icon while Files navigation, refresh, selection and opening the
valid files remain responsive; no decoder may run for the oversized samples.
Check the account's Files `show-image-thumbnails` choice before and after the
run and leave its remote-folder behavior unchanged. The application overview
must show the existing Flatpak viewer/player set only: no native `Document
Viewer`, `Papers`, or FFmpeg player entry. Record both a grid view showing the
valid previews and a responsive Files view with the broken and oversized
icons, one picture from each suite and account type if the sessions differ.

Keep the pictures with the VM results and apply the proven label only after
all checks pass on both suites and both account types.

## Sundog desktop package validation

The [desktop-completeness plan](../plans/2026-10-05-sundog-desktop-completeness-plan.md)
records the package payload and its VM acceptance results. Run
`test/sundog-profile-test.sh` and `check-duplicate-packages.sh`, build with
`just sundog`, and inspect the artifact's executable helpers, KCMs, preview
plugins, dictionaries, and English handbooks. Package selection alone cannot
prove a visible action works: the original static profile test passed while
KRunner's Configure action could not find `kcmshell6`.

Build in an isolated VM/checkout when retaining local baseline artifacts:
`mkosi.clean` removes `output/*`. Use disposable copies of the prepared Incus
baselines for desktop checks. The local baseline setup is retained in
`output/incus-baselines/`; package-check scripts and non-secret results are in
`output/sundog-desktop-validation/`, both ignored by git. The plan carries a
self-contained results summary. Accessibility and input tooling installed in
a guest's temporary `/usr` overlay are test instrumentation, not image payload.

Check real Plasma actions and rendered content in fresh and updated VM user
sessions, including GTK3 Preview, XWayland font/icon propagation, live sensors,
unindexed-file metadata, thumbnail rendering, wallet entries, and local Help
with guest networking disabled. Hardware-dependent Thunderbolt authorization
is deferred to manual laptop validation. This package-only change does not
require additional deployment, rollback, or signing validation.

## Secure-bootc evidence boundary

`validate.yml`, `test-bootc-secure.yml` and
`bootc-secure-nightly.yml` run secretless static and fixture contracts.
`build-images.yml` PR jobs build locally without credentials; protected
publication validates the immutable OCI digest, secure artifact and
signature before promoting `latest`. The bootc-secure spike QEMU/OVMF/swtpm
path is feasibility evidence, not Firn installation evidence. The
`test/bootc-secure-image-contract-test.sh` checks the shipped JSON.
Update and rotation fixtures validate [harness protocols](../bootc-secure-operations.md#retained-update-and-rotation-harnesses)
and failure handling, not installed update or rollback.

Fresh-install evidence exists for **Snow, Floe and Sundog** as VM evidence only.
Argo workflow `bootc-only-iso-install-54wr4` (frostyard/lab
`argo/bootc-only-iso-install-test.yaml`, minideb 10.0.1.175, 2026-10-24)
installed `snosi-installer_20261023195508_x86-64.iso` (Firn 0.8.0, commit
f3c4b5dd; checksum authenticated by the signed `SHA256SUMS.gpg` index).
Every cell was bootc, unencrypted, Secure Boot on, on a blank Incus VM disk:

- `PASS: bootc/snow/none/sb=true image=ghcr.io/frostyard/snow:latest
  digest=sha256:6dc2232f62193dc7801e38e8730717e4e84f647592568e407cb9513422f1e379`
  (image version 20261023200056).
- `PASS: bootc/floe/none/sb=true image=ghcr.io/frostyard/floe:latest
  digest=sha256:b23cc05c2cf88729c534e09c0c68fd6417a45511b9514c1b03d533b2931138b0`
  (image version 20261023195819).

A PASS proves the Firn ISO install to a blank virtual disk, the Secure Boot
MOK chain through installed boot, first boot to a ready login prompt, a
btrfs-backed root (composefs overlay on btrfs `/sysroot`), and an installed
bootc image ref and digest matching the pin. It is not hardware
qualification and does not prove encrypted (LUKS/TPM) unlock, graphical
login, updates, rollback or the signed N/N+1 lifecycle. Firn's own
enforced-Secure-Boot E2E has still produced no evidence.

**Sundog** passed in a later run, Argo workflow
`bootc-only-iso-install-fjrk8` (same lab file, Sundog cell only, minideb
10.0.1.175, 2026-10-25):

- ISO `snosi-installer_20261024172447_x86-64.iso`, SHA-256
  `7618eb104914ad99a80164eb3b4094eaf50ea7c55522ce66db4bec5f71ac6a65`
  (checksum authenticated by the signed `SHA256SUMS.gpg` index, signer
  fingerprint F37282A35CB6BDFEBFC8FE775A2EAC5C8216FD68); Firn 0.8.0, commit
  f3c4b5dd.
- `PASS: bootc/sundog/none/sb=true image=ghcr.io/frostyard/sundog:latest
  digest=sha256:f8937384af78aa7ded64528a9993364dbcc1dd86308e96b4bc2cc5f15ba6f7be`
  (image version 20261024185607).

The earlier Sundog `boot:no_report` (runs `bootc-only-iso-install-54wr4` and
`-xh2jv`) was a lab-harness race, not a Sundog defect: the serial getty's
vhangup cut the QA check's serial output. It is fixed by
[frostyard/lab#143](https://github.com/frostyard/lab/pull/143) (merge
`c7b84004`); root cause in
[frostyard/snosi#1123](https://github.com/frostyard/snosi/issues/1123).
The bootc-only installer also lists **Snowfield untested** on representative
Surface hardware: its catalog gate was waived, not passed. The
[manual Snow lab handoff](../specs/bootc-secure-lab-handoff.md) describes
how a Firn-installed host and distinct signed N/N+1 images can prove a
stage, reboot and rollback; no fixture or fresh-install test substitutes
for that live lifecycle record. Use
[secure operations](../bootc-secure-operations.md) for support, recovery,
incident and evidence-retention rules.

## CI and redirect worker

The `validate.yml` Worker job executes Node checks and a dry-run deployment
for `workers/native-installer-redirect/`. Actual deployment is owned by
`deploy-native-installer-redirect.yml`; the Worker retains the ISO's
stable URL despite its name. `nightly-compliance.yml` reruns the ISO
publisher fixture, bootc publication guards, sysext signatures and runtime
`/etc` policy without credentials or live artifacts. See [CI/CD](ci-cd.md)
for the workflow boundaries and [build pipeline](build-pipeline.md) for
runtime update state.

## Automatic Flatpak updates: VM check

On current Snow images built from the change, boot one Trixie VM and one
Forky VM. Record image and Flatpak/Bazaar versions; use a test remote and
record the deployed commits before and after each check. The local fixture
is not evidence for these checks:

1. Install older test apps into the default system and per-user installations,
   including a per-user app whose runtime is only installed system-wide.
   Publish an update that changes the extra-data URL, checksum and size but
   leaves sandbox access unchanged. At the GDM greeter, verify a timer
   firing in the greeter account makes no requests to the Flatpak remote,
   including with Forky's dynamic greeter. Log into GNOME as a regular
   desktop user, leave Bazaar closed, and let `snow-flatpak-update.timer`
   fire. Both scopes should update without a password prompt. Keep an app
   open through the update and verify that it remains usable; a new launch
   should use the new deployment. Check both a clean install and a bootc
   upgrade from a previous image where Bazaar's auto-update key was unset.
2. Publish another update that adds a sandbox permission (such as network
   access). Check that its old commit remains active after the timer, a
   review notification appears, and an unrelated update still deploys.
   Open Bazaar and verify that its manual update shows the added access:
   decline it and check the commit is unchanged, then accept it and check the
   new commit. Check manual update in Snow Manager separately.
3. Turn on NetworkManager's metered setting and verify the timer makes no
   requests to the remote. Verify manual update still works on that link.
   Repeat on an unmetered link and check the timer resumes. Also try an
   unknown metered status and an unavailable NetworkManager query.
4. Go offline or fail the remote mid-update. Check the installed app remains
   usable and the next scheduled check succeeds after connectivity returns.
5. On separate upgraded accounts, set an explicit Bazaar opt-out before
   upgrading and mask `snow-flatpak-update.timer` after upgrading. Verify
   each account stays opted out across sign-outs and another deployment,
   with manual updates still available. Run opt-out tests without another
   desktop account concurrently updating the shared installation.
6. On a build with the runtime-move change, reproduce a real Flathub
   runtime move. Record the image and Flatpak versions, scope, app refs and
   old and new commits and runtime refs. Start with the old app deployment
   and with the destination runtime absent. Confirm the app's sandbox
   permissions are unchanged. Leave Bazaar closed and let Snow's timer
   run in an unmetered graphical user session, with no manual update or
   preinstallation of the new runtime. Verify the app commit and new
   runtime (and required extensions) deploy in the same scope without a
   prompt and the app launches against that runtime. Check a per-user
   install and a default system install, recording what happens to the
   old runtime and any Polkit refusal; a user-view fixture does not test the
   system helper. For system installs, record the desktop account's role
   and whether existing policy authorizes the runtime install and cleanup.
   For an account outside the `sudo` group, check a system app move with a
   missing runtime and one where the runtime is present but an app
   extension is missing. Each leaves the old app deployed, sends the
   review notice, and starts no payload downloads, including on a second
   check. Remote metadata requests are expected. Install the missing
   dependencies as an administrator, then verify the same non-admin
   account can update the app automatically.

## Snow app downloads

[ADR-0074](../adr/0074-offer-download-help-for-debian-packages.md) covers the
`.deb` system default. `test/default-apps-test.sh` uses isolated XDG
directories, real GIO MIME lookup and launch, and stub desktop commands. It
models the relevant default lines from Trixie and Forky's
`gnome-session-common`. It checks help, handoff to installed package viewers,
and saved-choice precedence. For Windows downloads
([ADR-0077](../adr/0077-offer-download-help-for-windows-programs.md)) it opens
inert PE, NE, DOS and generic MZ samples with `.exe`, `.scr`, `.com` and no
suffix, plus `.dll`, `.sys`, `.efi`, `.bat`, `.url`, `.lnk` and `.msi`. It
exercises Wine's claims in system and user locations, checks the Bottles
handoff, and verifies that `.bat` and `.url` open in Text Editor or a saved
`text/plain` default when Bottles does not claim them. Without a text handler
those files show help. It checks that the Windows program and shortcut help
says the file is made for Windows and Snow did not run it, while `.deb`,
AppImage and `.bat`/`.url` fallback help keeps the original text, and that no
file path or content enters the window. The fixture compares MSI and ordinary
file defaults before and after the override. A synthetic Files launch context
checks both `Open` platform-data fields on a warm D-Bus editor for `.bat` and `.url`,
and both environment variables on a stub Bottles `Exec`. A cold D-Bus
package viewer also checks the startup-ID fallback. These checks do not
exercise Files, the real apps, or compositor focus in a live session.

Run the following on **each** of Trixie and Forky Snow, with the core Flatpaks
present. Log in after deploying the image so the user environment generator
has run. Use a disposable user and an inert Debian package.

1. With no saved default and no package viewer, double-click the `.deb` in
   Files. It shows **How to get apps on Snow** instead of opening File Roller,
   with no sentence about Windows. Close dismisses the window; Open App Store
   opens Bazaar without the file. File Roller is still offered in **Open With**.
2. Install a package viewer that registers the Debian package MIME type but
   do not set it as the default. Double-click the same `.deb`. The viewer
   gets the file without showing Snow's help. Do not install the package.
3. While the viewer is installed, open the package once with File Roller
   from **Open With**, then set File Roller as the default and open it again.
   Both opens go straight to File Roller. Clear the saved choice and verify
   that the viewer gets the file again.

Then use inert Windows samples on each suite:

1. With no saved default and no Wine or Bottles, double-click recognized
   `.exe`, `.scr`, `.com`, `.dll`, `.sys`, `.efi` and extensionless Windows
   executable samples and an inert `.lnk`. Expect Snow's help saying the file
   is made for Windows, so Snow did not run it. Double-click `.bat` and
   `.url`; expect Text Editor. Leave it running, put Files in front, and open
   each again. Verify that Text Editor comes forward with the file, as on
   stock Snow. Change the default for `text/plain` and verify both open in the
   newly selected app. If no text app is installed, `.bat` and `.url` show
   help without the Windows sentence.
2. Repeat with Wine installed in each supported scope. The same files still
   show help or open in the text app as above; none goes to Wine. Check that
   Wine and File Roller remain in **Open With** where they claim the type.
3. With Bottles installed and set up, open samples of the types it claims.
   Check that it asks for a bottle; do not choose one. Verify that MSI
   still opens as before, and that saving a default for a file's own type
   bypasses Snow's opener.
