# firn-installer — the single installer ISO

Successor to `shared/native-installer` per firn's ADR-0010: **one**
installer ISO for all four snosi bootc products, with
[firn](https://github.com/frostyard/firn)'s frontends as kiosks and a
package payload for firn's bootc installer steps. A GRUB menu picks the tty1
frontend: firn-gui in the cage compositor (the default) or firn's TUI; the
TUI always runs on ttyS0 too (see [Boot menu](#boot-menu-graphical-or-console)
and [Start with speech](#start-with-speech)
and [ADR-0022](../../docs/adr/0022-installer-graphical-and-console-boot-entries.md)). `mokutil` (Secure Boot
mok-stage) and `flatpak` (flatpaks step and offline seed) stay in the payload
because Firn's bootc steps declare them.

## The firn binaries come from the frostyard apt repo

`mkosi.conf` installs `Packages=frostyard-firn=0.16.0` and
`Packages=frostyard-firn-gui=0.16.0` from [Frostyard APT's trixie main
component](https://repository.frostyard.org/debian/dists/trixie/main/binary-amd64/Packages.gz).
CI needs no sibling Firn checkout. The two pins select the same release;
its graphical frontend uses GTK 4 and provides `--kiosk`. The postinst
fails the image build if
`/usr/bin/firn`, `/usr/libexec/firn-gui/firn-gui`, cage, or a library or
font firn-gui loads at runtime is missing: `frostyard-firn-gui` declares no
dependencies, so `mkosi.conf` lists its graphics stack explicitly.

For dev testing of *unreleased* firn, the `just firn-installer` /
`just firn-installer-iso` recipes still run `_firn-binary` and
`_firn-gui-binary` first, which build from a sibling checkout into the
gitignored `tree/usr/bin/firn` and `tree/usr/libexec/firn-gui/firn-gui`
(ExtraTrees then overrides the packaged binaries; a checkout without the
`gui/` module keeps the packaged firn-gui). These recipes still resolve
both APT pins; binaries in the tree do not bypass package resolution.
If the pinned debs are unavailable, drop the two pins only in a disposable
build checkout and supply the `/usr/bin/firn-gui` symlink to
`../libexec/firn-gui/firn-gui`. With published pins, run:

```sh
# FIRN_SRC defaults to ../firn relative to this repo's root;
# worktree users must point it at a real checkout:
FIRN_SRC=/path/to/firn just firn-installer
```

## Keyboard layouts on the live ISO

`firn-gui-session` supervises Cage via `firn-gui-keyboard.py`. It starts
Cage in English (US). Firn and the supervisor negotiate a restart over the
`FIRN_KEYBOARD_SOCKET_V1` Unix socket, inside the unit's private runtime
area. Only the socket address and the XKB keymap identifiers are exported.
The supervisor holds the answers in memory and passes them directly to the
next Firn process; a normal exit still hands tty1 to the console. It sets a
fresh `XDG_RUNTIME_DIR` for each Cage process. The speech entry also starts
a fresh bus, audio stack and Orca for every compositor.

On the local terminal, Firn can use `ckbcomp` and `loadkeys` to load the
account layout, then restore English (US). Serial and SSH clients map their
own keys. MokManager stays on English (US). For disk passphrases, follow the
layout shown by Firn: a non-US layout requires both a verified image that
[advertises startup keyboard support](../../docs/adr/0067-use-the-installed-keyboard-at-disk-unlock.md)
and a supported layout that Firn can apply locally. If either is missing,
Firn gives English (US) instructions for the disk passphrase.

## The product catalog is snosi's

`catalog.json` ships to `/etc/firn/catalog.json`, which firn reads as a
**wholesale** override of its compiled-in picker list (firn ADR-0010:
the catalog is media payload). Adding a product to the installer is
therefore a snosi change: add the entry here — every product must be
listed, and bootc entries must satisfy firn's `checkCatalog` (`ref` +
`cosign_pub_key`, no `product`). The
pinned `cosign` CLI (scripts/build/cosign.chroot; `/usr/bin/cosign` is a wrapper
that adds `--new-bundle-format=false` to `verify`) and
`/usr/lib/snosi/cosign.pub` back the bootc entries' signature
verification — firn's preflight requires both.

On Snow and Snowfield, the installer preselects `kvm` for the account it
creates; the person installing can clear it. Keep the ISO's pinned installer
packages in step with `default_groups`: the terminal installer drops a
preselected group if the package does not offer it as an option.

## Wi-Fi on the local console

On compatible Firn packages, the graphical Welcome screen shows a
`firn-wifi <layout>` command for tty2; the local terminal wizard runs the
same helper on tty1. It uses `ckbcomp` and `loadkeys` to apply the selected
map, starts `nmtui connect` on that VT, and restores US on exit. The lock
in `/run` excludes Firn's local terminal password steps because the
kernel's map is shared across VTs. The helper refuses serial and SSH
terminals; NetworkManager alone handles Wi-Fi credentials. Wi-Fi does
not restart either Cage or Orca.

## Kiosk units

`tree/usr/lib/systemd/system/firn-kiosk.service` (TUI on tty1) and
`firn-kiosk-serial@.service` (TUI on a serial console) started as copies of
firn's kiosk units. Firn's tree no longer carries them, so this directory
holds the live copies. `firn-gui.service` and
`/usr/lib/firn/firn-gui-session` (the graphical kiosk) belong to the snosi
ISO, like `firn-flatpak-seed.service`.

All are enabled with static wants links, never `[Install]`:

| Link | Starts | Under |
|---|---|---|
| `multi-user.target.wants/firn-kiosk-serial@ttyS0.service` | TUI on ttyS0 (the ISO's `console=ttyS0`) | all entries |
| `multi-user.target.wants/firn-flatpak-seed.service` | the offline seed mount | all entries |
| `firn-console.target.wants/firn-kiosk.service` | TUI on tty1 | console entry, `default.target` |
| `firn-graphical.target.wants/firn-gui.service` | firn-gui in cage on tty1 | both graphical entries |

The graphical kiosk uses `RestartMode=direct`: each retry must not hand tty1
to the TUI. Otherwise the TUI can hit its own start limit as the graphical
kiosk repeatedly starts and stops it. That graphical handoff is independent
of the serial installer on ttyS0.

Both TUI units retry failed exits after two seconds, up to three starts in
60 seconds. A failed setup or install can return to the wizard when dismissed;
so can quitting in versions that exit nonzero. A clean exit is also how the
TUI ends after a completed install, so it does not start another wizard.
After a clean exit or exhausted retries, `firn-kiosk-stopped@.service`
prints “Restart the computer to continue.” on the same console, after the
kiosk releases it. On tty1 this happens after systemd clears the old screen.

## Boot menu: graphical or console

`tools/build-iso.sh` writes one `grub.cfg`, used by both the optical
(ISO9660) and USB-stick (GPT ESP) boot paths. It shows a five-second menu on
the display and, through firmware console redirection, on serial:

| Entry | Hotkey | Kernel argument |
|---|---|---|
| Install snosi (graphical), the [default](../../docs/adr/0052-start-the-graphical-installer-by-default.md) | `g` | `systemd.unit=firn-graphical.target` |
| Install snosi (console) | `t` | `systemd.unit=firn-console.target` |
| Install snosi (graphical with speech) | `s` | `systemd.unit=firn-graphical.target firn.speech=1` |

All entries print a loading message before GRUB reads the kernel and the
large initramfs, which can take several minutes from a USB stick or DVD. The
signed GRUB has no progress module, so there is no progress bar (snosi#1097).

`firn-gui-session` waits up to 10 s for a DRM device. Without one (a
serial-only server, a VM without a display, a GPU no kernel driver
supports) it exits 77 and `firn-gui.service` hands tty1 to the TUI at once.
A clean exit (Quit or Close) or three crashes within the 60-second start
window also hand tty1 to the TUI. firn-gui runs as root under cage, so it
skips pkexec. GTK 4 can draw on the CPU. The ISO does not explicitly
include Mesa's Vulkan drivers; do not assume GPU acceleration.
Both graphical entries start Cage through the keyboard supervisor
`firn-gui-keyboard.py`. The ordinary entry runs Firn directly inside Cage
with `--kiosk`; the speech entry runs the speech launcher inside Cage in
its own D-Bus session. The supervisor starts Cage with English (US) and
relaunches it with the requested XKB layout when Firn asks, passing wizard
choices over a private socket without writing them to disk. Both entries
use Firn's fullscreen kiosk mode without window controls.
`firn-gui.service` sets `Environment=LP_NUM_THREADS=0` for both entries to
avoid a race between llvmpipe workers and virtio-gpu frame copies. In the
reported virtio-gpu comparison, 36 of 40 screens stayed stale without the
setting, versus 0 of 40 with it.

The graphics stack costs RAM on every boot, because all entries share one
initramfs. Measured against the TUI-only ISO: 121 more packages, +292 MiB of
rootfs (191 MiB of it Mesa and LLVM, which cage's wlroots and Xwayland pull
through `libgbm1`), +90 MiB of initramfs and +103 MiB of ISO (783 MiB). The
rootfs is a tmpfs capped at half of RAM, and the compressed initramfs is
held until it is unpacked, so the minimum RAM to boot rose from 3584–3840 MiB
to 4352–4480 MiB (QEMU probes). `xfsprogs`, added so XFS installs work
(#1158), brings `libicu76` and a minimal Python 3.13: 14 more packages and
+72 MiB of rootfs, raising the minimum to 4480–4608 MiB. The documented
4.5 GiB figure predates the speech stack. The larger rootfs is unpacked
for every entry, so machines with 4.5 GiB should no longer boot any entry.
Allow at least 6 GiB for
smoke tests; `test/firn-installer-ui-boot-test.sh` uses 6 GiB for the console
and ordinary graphical entries.

### Start with speech

1. Connect wired headphones or speakers, or use the computer's built-in
   speakers. Boot from the installer USB or DVD.
2. As soon as the firmware starts the installer media, tap **S** repeatedly
   for a few seconds. **S** selects **Install snosi (graphical with speech)**
   in the five-second GRUB menu. GRUB itself does not speak. If you miss
   the window, the ordinary graphical installer starts without Orca.
   Reboot from the media and press **S** again for speech.
3. Wait for Orca and the installer to start. Loading from USB or DVD can
   take several minutes. Press **Tab** or **Shift+Tab** to move between
   controls. On a keyboard with a numeric keypad, press its **+** key
   twice quickly to read the visible Welcome screen in Orca's default
   desktop layout. Press **Enter** on Welcome to get started.

Orca uses an offline eSpeak NG voice: no login, shell or network is needed
for speech. Fetching installation images is separate and still needs a
network.

The live graphical session starts and stops its own Speech Dispatcher;
the Debian system daemon is masked only on the ISO. Speech uses the default audio
output; prefer a single connected output for testing. The ISO includes
Intel SOF firmware for supported built-in audio; if built-in audio stays
silent, try wired USB audio. The graphical entry selected by **G** does
not start Orca. The console and no-display fallback do not provide speech.

In the speech entry only, Orca and Firn use X11 through cage's Xwayland:
Orca otherwise misses keyboard events from the GTK 4 client. To avoid
speaking passwords, the launcher disables Orca key echo (including for
non-password fields), honoring `XDG_DATA_HOME` for the Orca settings, and
sets `FIRN_SCREEN_READER=1` for Firn only. Firn
keeps passphrase and password fields masked and omits **Show passwords**;
confirmation fields and mismatch messages are still available. The ordinary
GUI uses Wayland and does not change its password display controls.

## Existing LVM and RAID metadata

The ISO ships `lvm2` so Firn can inspect existing volume groups with `pvs`
and deactivate a group with `vgchange` only after the user confirms the
release. The live `lvmlocal.conf` disables both event-based activation and
automatic volume activation. The ISO masks `blk-availability.service` so
shutdown cannot deactivate other volume groups through that unit. The ISO
does not ship `mdadm`, so userspace
does not automatically assemble old MD arrays with that tool. Firn refuses a
target that requires stopping an already active MD array when `mdadm` is
missing. The postinst checks the effective LVM values, the mask, and the
tools in the built rootfs.

## SSH host keys

The ISO runs sshd as a debug and lab path, with Debian's default
`PermitRootLogin prohibit-password` and no shipped `authorized_keys`. It
ships no SSH host keys: every download shares the ISO's bytes, so a baked
key would let anyone impersonate any booted installer
([ADR-0019](../../docs/adr/0019-no-build-time-private-keys-in-images.md)).
The postinst removes the keys openssh-server generated during the build,
and `shared/security/no-private-keys.finalize` fails the build if one
remains. On every boot `sshd-keygen.service` runs `ssh-keygen -A` before
sshd, through the base image's drop-in that keys it on the missing ed25519
key instead of first-boot detection. Each boot therefore presents new host
keys, and an SSH client sees a changed key after every reboot.

## Offline flatpak seed (firn ADR-0006 media obligation)

firn provisions system flatpaks into the target **at install time,
offline-first**: it copies the installer medium's own
`/var/lib/flatpak` system installation into the installed system, then
downloads anything missing over the network
([firn ADR-0006](https://github.com/frostyard/firn/blob/main/docs/adr/0006-install-time-offline-first-flatpaks.md),
`internal/flatpak/flatpak.go` — `hostFlatpakDir = "/var/lib/flatpak"`).
For that to be the common path rather than the degraded one, the
installer medium must present a **populated** `/var/lib/flatpak` at
install time. This is how it gets one.

### Why a data area, not the initramfs (Option A)

`tools/build-iso.sh` packs the **entire** installer rootfs as the
kernel's initramfs (cpio+zstd), unpacked wholesale into tmpfs at boot —
it all lives in RAM. The seed is the core desktop apps from Snow's list
**plus their GNOME/freedesktop runtimes** — several GiB. Put
inside the rootfs it would blow the RAM budget the ISO test tracks.

So the seed rides the ISO as a **data area outside the initramfs**: a
squashfs file on the ISO9660 filesystem, on the physical medium, mounted
into RAM by nobody. Only what firn actually copies for a given install
crosses into the target.

### Build time — `just firn-flatpak-seed`

Reads the app IDs from Snow's core list (see below) and builds a standalone
flatpak **system** installation tree into `output/firn-flatpak-seed`
(gitignored) via a `flatpak --user` install pointed there with
`FLATPAK_USER_DIR` — the on-disk layout of a user and a system
installation is identical (`repo/` + `app/` + `runtime/` + `exports/`,
`bare-user-only` repo), and `flatpak list --system` reads it verbatim
once mounted at `/var/lib/flatpak`. Building `--user` needs no root and
no `flatpak-system-helper`/polkit on the build host.

Critical detail: the recipe hides the build host's own flatpak
installations during resolution (`FLATPAK_SYSTEM_DIR` and
`FLATPAK_CONFIG_DIR` point at throwaway empty dirs). Otherwise, if the
host already has e.g. `org.gnome.Platform` installed, flatpak treats each
app's runtime dependency as already satisfied and does **not** copy the
runtime into the seed — the seed then ships apps with no runtime and the
offline install is silently broken. Flathub is pinned as the seed remote
(the same remote firn adds for its network-download leg).

The recipe is **slow** (network + several GiB of disk). Run it once
before `just firn-installer-iso`.

### ISO assembly — `tools/build-iso.sh`

`firn-installer-iso` passes the seed tree to `build-iso.sh` via
`FIRN_FLATPAK_SEED_DIR` **if it exists**. `build-iso.sh` squashes it into
`firn-flatpak-seed.squashfs` in the ISO9660 tree with `mksquashfs
-all-root` — every file becomes uid/gid 0 regardless of the unprivileged
user that built the tree, so the mounted `/var/lib/flatpak` presents as
root-owned like a real system installation and firn's tar-copy carries
root ownership into the target. The Debian-signed shim/GRUB chain, the
El Torito/GPT-hybrid layout, and the `SNOSI_INSTALLER_<version>` volume
ID are untouched.

The seed is **optional**: with no seed tree, `build-iso.sh` builds a
seedless ISO (a fast/offline build) and firn falls back to network at
install time. A missing seed is never a build failure (ADR-0006
report-don't-fail).

### Runtime — `firn-flatpak-seed.service`

`tree/usr/lib/systemd/system/firn-flatpak-seed.service` (a oneshot,
enabled via the `multi-user.target.wants/` symlink like the kiosk units)
runs `tree/usr/lib/firn/firn-flatpak-seed-mount` before the kiosk
starts. That script finds the boot medium by its ISO9660 label prefix
(`SNOSI_INSTALLER_*` / `FIRN_INSTALLER_*` — the same label firn matches
for medium detection), mounts it read-only, and loop-mounts
`firn-flatpak-seed.squashfs` read-only at `/var/lib/flatpak`. If there is
no medium or no seed on it, the script exits 0 (no-op) and firn uses the
network — a seedless ISO still boots. This unit is the **snosi ISO's
own** (unlike the firn-owned kiosk units).

### The core flatpak list comes from `flatpaks/`

Each product's core Flatpak set lives in [`flatpaks/`](../../flatpaks/)
and is published as the image's `org.frostyard.core-flatpaks` label
(frostyard/firn ADR-0018). Firn reads that label for the chosen image, so
the ISO carries no core list of its own: the former
`/usr/share/firn/core-flatpaks.json` fallback, which gave every product
Snow's set, is gone, and `test/firn-installer-iso-test.sh --static`
keeps it off the medium.

The optional seed reads the app IDs directly from `flatpaks/snow.json`,
including Firefox. Rebuild an older seed to add Firefox.
The seed is Snow's set only: Firn copies the whole seeded installation,
so seeding other products' sets would put them on every install.
