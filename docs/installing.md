# Installing published Snosi images

Firn is the supported installer for published Snosi images. The x86-64 ISO
offers only bootc/composefs Snow, Snowfield, Floe and Sundog choices
([ADR-0018](adr/0018-remove-native-ab-and-nbc-lanes.md)). Its retained
`isos/native/v1/` URL is a publication namespace, not an A/B installer.

Installation erases the selected target disk. Back up anything you need and
verify that the backup is readable from another machine before booting the
installer.

## Choose an image

> Native A/B and nbc hosts receive no new updates after **2026-09-30**.
> Back up and reinstall with a bootc image. Previously published images may
> contain the original [ADR-0015](adr/0015-retire-native-ab-images-and-nbc-installs.md)
> EOL notice; newly built bootc images do not ship that notice.

> Source removal deletes no R2 objects. Future published-object disposal
> requires the separate exact-object gate in
> [ADR-0018](adr/0018-remove-native-ab-and-nbc-lanes.md).

The same Firn image picker offers all current products:

| Family | Products | Update model | Target disk guidance |
| --- | --- | --- | --- |
| bootc | `snow`, `snowfield`, `sundog`, `floe` | Atomic bootc/composefs deployments | Use at least 30 GiB |

Use a larger disk when possible. Applications, containers, Flatpaks, home
directories, and update state all consume mutable disk space.

- **Snow** is the general-purpose GNOME desktop.
- **Snowfield** is the GNOME desktop for Microsoft Surface devices; its
  representative Surface hardware installation is **untested**. Its former
  hardware gate was waived for inclusion in the bootc-only catalog.
- **Sundog** is the bootc-only KDE Plasma desktop
  ([ADR-0016](adr/0016-name-kde-bootc-product-sundog.md)).
- **Floe** is the headless server image.

Firn requires UEFI. It supports machines with or without Secure Boot, TPM 2.0,
or disk encryption, but makes each security choice explicit. A TPM can provide
automatic unlock; without one, choose a passphrase or recovery-key mode that
fits the selected image family.

Firn being the supported installer does not by itself establish production
bootc Secure Boot support. The secure bootc fresh-install, update, and hardware
evidence gates remain governed by
[Bootc Secure Operations](bootc-secure-operations.md); do not treat an ordinary
Firn bootc install as that evidence.

## Download and verify Firn

The stable URL redirects without caching to the immutable, versioned ISO named
by the signed checksum index. Download and check the ISO in one block:

```bash
(
  set -e
  base=https://repository.frostyard.org/isos/native/v1

  curl -fL "$base/snosi-installer-latest-x86-64.iso" -o snosi-installer.iso
  curl -fL "$base/SHA256SUMS" -o SHA256SUMS
  curl -fL "$base/SHA256SUMS.gpg" -o SHA256SUMS.gpg
  curl -fL \
    https://raw.githubusercontent.com/frostyard/snosi/main/shared/native-ab/keys/import-pubring.gpg \
    -o snosi-native-update-pubring.gpg

  keys="$(gpg --batch --show-keys --with-colons --fingerprint snosi-native-update-pubring.gpg)"
  fingerprint="$(
    printf '%s\n' "$keys" | awk -F: '
      $1 == "pub" { primary = 1 }
      $1 == "fpr" && primary { print $10; primary = 0 }
    '
  )"
  if [ "$fingerprint" != F37282A35CB6BDFEBFC8FE775A2EAC5C8216FD68 ]; then
    printf '%s\n' 'Wrong signing key fingerprint. Do not use this ISO.' >&2
    exit 1
  fi

  gpgv --keyring ./snosi-native-update-pubring.gpg SHA256SUMS.gpg SHA256SUMS
  expected="$(
    awk '$2 ~ /^snosi-installer_[0-9]{14}_x86-64\.iso$/ { print $1; exit }' SHA256SUMS
  )"
  if [ -z "$expected" ]; then
    printf '%s\n' 'No installer checksum found. Do not use this ISO.' >&2
    exit 1
  fi

  printf '%s  %s\n' "$expected" snosi-installer.iso | sha256sum -c -
)
```

Continue only if the block ends with `snosi-installer.iso: OK`. If any
command fails, do not write the ISO. Run the whole block again to download
and check fresh files.

Firn also verifies the selected bootc payload against the committed Cosign
key and exact repository identity before writing it.

## Write and boot the installer

Use a graphical disk-imaging tool's **Restore Disk Image** operation, or write
the ISO from a Linux terminal. The destination must be the whole USB device,
such as `/dev/sdb`, not a partition such as `/dev/sdb1`.

1. Insert a USB drive and identify it by size, model, and serial:

   ```bash
   lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TRAN,MOUNTPOINTS
   ```

2. Unmount every mounted partition on that USB drive.
3. Write the ISO from a terminal. Replace `/dev/REPLACE-ME` with the path to
   your USB drive. This permanently erases the selected disk. At the prompt,
   check that the size, model, and serial match your USB drive and that none
   of its partitions are mounted. Type the displayed device path only if
   those checks pass. Otherwise, press Enter to cancel. Do not reconnect
   drives between checking and writing.

   ```bash
   (
     set -e
     ISO=snosi-installer.iso
     DISK=/dev/REPLACE-ME  # replace with the whole USB device

     if ! test -f "$ISO" || ! test -b "$DISK"; then
       printf '%s\n' 'Need the ISO file and a block device. Nothing written.' >&2
       exit 1
     fi
     device_type="$(lsblk -dn -o TYPE -- "$DISK")"
     if [ "$device_type" != disk ]; then
       printf '%s\n' 'Select a whole disk, not a partition. Nothing written.' >&2
       exit 1
     fi

     lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TRAN,MOUNTPOINTS -- "$DISK"
     printf 'Type %s to erase it, or press Enter to cancel: ' "$DISK"
     if ! IFS= read -r confirmed </dev/tty || [ "$confirmed" != "$DISK" ]; then
       printf '%s\n' 'Canceled. Nothing written.' >&2
       exit 1
     fi

     sudo dd if="$ISO" of="$DISK" bs=4M status=progress conv=fsync
     sync
   )
   ```

   Wait for the block to finish. Check that `dd` printed a byte count and
   reported no errors before you remove the drive.

4. Reboot, open the firmware's one-time boot menu, and select the UEFI entry
   for the USB drive. Do not select the disk you intend to install onto.

## Install with Firn

The installer runs entirely from RAM. Allow at least 6 GiB of memory.
Machines with 4.5 GiB should no longer boot any entry: all entries unpack
the same live rootfs. The boot menu waits five seconds and then boots the
default entry:

- **Install snosi (graphical)**, the [default](adr/0052-start-the-graphical-installer-by-default.md), runs Firn's graphical
  installer on the local display. It needs no GPU acceleration. On a machine
  with no usable display it falls back to the terminal wizard. You can also
  select **Use the console installer** from the graphical installer.
- **Install snosi (console)** runs Firn as a terminal wizard on the local
  display. Press **T** at the menu to select it.
- **Install snosi (graphical with speech)** starts Orca with offline speech.
  Connect headphones or speakers and tap **S** repeatedly as the firmware
  starts the installer media to catch the five-second boot menu. Wait for
  the installer to speak, then use **Tab** and **Shift+Tab** to move between
  controls. The menu itself does not speak. If you miss it, the ordinary
  graphical installer starts without Orca; reboot and press **S** again. See [Start with speech](../shared/firn-installer/README.md#start-with-speech).

Under all entries the terminal wizard also runs on the serial console
(`ttyS0`), so a headless machine can always be installed over serial. Run
only one installation at a time. Both frontends apply the bootc storage and
trust pipeline.

After you choose an entry, the installer prints "Loading the snosi installer
into memory." Loading can take several minutes from a USB stick or DVD, and
the screen can then stay blank for a short time. Wait; the boot did not fail.

The installer downloads the system image. Plug in an Ethernet cable with
internet access, or connect to Wi-Fi before you continue.

On the graphical installer's **Welcome** page, Firn checks the connection.
If you're offline, it checks again on its own. Select **Check again** to retry
now. This does not check whether the image you choose can be downloaded.

If the terminal installer shows a **Network** step on the local display,
choose **Open Wi-Fi** to connect with the keyboard layout you chose. Quit the
Wi-Fi tool to return to the installer.

For any other installer on the local display (graphical, or terminal without
a **Network** step):

1. On graphical **Welcome**, choose your keyboard layout if there is a picker.
   If the Wi-Fi console cannot use your chosen layout, choose English (US)
   on **Welcome** or plug in Ethernet. On some older media, the picker is on
   **Region** instead. To connect to Wi-Fi, press **Ctrl+Alt+F2** to open a
   text console and log in as `root`.
2. If the installer shows a `firn-wifi` command, run it, select your Wi-Fi
   network, and use the chosen layout for the password if prompted. If
   `firn-wifi` cannot load the map, retry or plug in Ethernet.
   If the installer shows no `firn-wifi` command, run `nmtui`, choose
   **Activate a connection**, select your network, and use English (US) keys
   for the password if prompted.
3. Once connected, quit the Wi-Fi tool and run `chvt 1` to return to the
   installer. If you switched to English (US) on **Welcome** just for Wi-Fi,
   choose your preferred layout again there before continuing.

The serial console on this ISO runs the installer and does not offer a shell.

Once you are connected, install with Firn:

1. Select the bootc product.
2. Select the target disk by its path, model, serial, size, and transport.
   Firn refuses the installer medium, mounted or ambiguous disks, and targets
   that cannot hold the selected bootc installation.
3. Choose the filesystem and the encryption and Secure Boot settings offered
   for your hardware. With Firn 0.16.0, the graphical installer turns on disk
   encryption when it detects a TPM 2.0. Older media can start with
   **No encryption** even with a TPM. You can change the setting on **Security**.
   When setting a disk passphrase, use the layout shown next to the field.
   See [Startup keyboard](bootc-secure-operations.md#startup-keyboard) for
   supported layouts and US fallback. MokManager still uses English (US).
4. Set the hostname, locale, time zone, and first user and groups. If your
   installer offers the keyboard layout picker on a later page instead of
   **Welcome**, choose your layout there. Add SSH keys and system Flatpaks
   if you want them. On Snow and Snowfield, adding an SSH key also turns on
   SSH; without a key, SSH stays off until you turn it on in **Settings → System → Secure Shell**.
   On the graphical installer's **Region** page, type a city name in **Time zone**
   and pick a match.
5. Review the generated recipe. Confirm erasure by typing the exact target-disk
   path; a mismatch aborts before destructive work.
6. Wait for payload verification and installation to finish. If Firn displays
   a generated recovery key, copy it to a password manager, separate removable
   media, or paper before acknowledging the screen. Losing both TPM access and
   the external recovery credential can make encrypted data unrecoverable.
7. Reboot and remove the USB drive.

### Complete MOK enrollment

If Secure Boot is on and you chose to enroll snosi's key, the blue MokManager
menu opens without a countdown on the first boot when you install with current media.
Answer it right away: if you wait, the machine can restart on its own and
lose the request. If you see a countdown on an older installer, press a key
before it ends.

1. Select **Enroll MOK**.
2. Select **Continue**, then **Yes**.
3. Enter the one-time MOK password you set in Firn.
4. Select **Reboot**.

If you miss the menu and see "Verification failed: (0x1A) Security Violation",
[recover the enrollment](#recover-from-a-missed-mok-enrollment).

### Recover from a missed MOK enrollment

You do not need to install again or turn off Secure Boot.

The installer saves `snosi-secure-boot-key.cer` on the EFI System Partition.
You can enroll it without the installer USB drive or the one-time password:

1. At "Security Violation", select **OK**. Press a key if you see a countdown.
   If asked for an existing MokManager password, enter it.
2. Select **Enroll key from disk**, then **EFI-SYSTEM**, then
   `snosi-secure-boot-key.cer`.
3. Select **View key 0**. The file name alone is not enough: compare the
   fingerprint with snosi's:

   ```text
   E6 E0 44 C0 19 2C 2B DA A5 D9 A0 CB 7D 57 25 14 49 7B 49 49
   ```

4. If it does not match, stop. Do not enroll the key. If it matches, press a
   key to go back and select **Continue**, **Yes**, then **Reboot**.

See [Firn's Secure Boot guide](https://github.com/frostyard/firn/blob/v0.16.0/site/content/guides/secure-boot.md#recover-from-a-missed-enrollment)
for more help with the key menu.

#### Use a verified installer USB drive

If you used an older installer or the key file is missing, request enrollment
again from an installer USB drive that you
[downloaded and verified](#download-and-verify-firn):

1. Start the installer and press **Ctrl+Alt+F2**. Log in as `root`; there is no
   password.
2. Run these commands. `mokutil --import` asks for a new one-time password;
   `--timeout -1` removes the 10-second countdown from the blue screen.

   ```bash
   openssl x509 -in /usr/lib/snosi/mok.crt -outform DER -out /tmp/snosi.cer
   mokutil --import /tmp/snosi.cer
   mokutil --timeout -1
   poweroff
   ```

3. Remove the USB drive, start the machine and
   [complete the enrollment](#complete-mok-enrollment) with the new password.

## After installation

For a bootc image, confirm the deployment and update timer:

```bash
systemctl is-system-running
sudo bootc status
sudo snosi-update-status --check
sudo snosi-stream
systemctl list-timers bootc-update-stage.timer
```

The OS update timer runs hourly. It stages an available deployment for the
next natural reboot; it never forces a reboot.

On Snow and Snowfield, scheduled OS, Homebrew and feature (sysext) updates
skip a connection that NetworkManager reports as metered. They check again
at the next scheduled run. If a scheduled OS update run was deferred, the login
message (MOTD) and `sudo snosi-update-status` say so until a later
scheduled run proceeds or the system reboots. Homebrew and feature deferrals
appear only in the journal. There is no new desktop notification. To find the
deferrals:

```bash
journalctl -u snosi-update-unmetered@bootc-update-stage.service
journalctl -u snosi-update-unmetered@brew-update.service -u snosi-update-unmetered@brew-upgrade.service
journalctl -u snosi-update-unmetered@updex-update.service
```

To stage an OS update now, use Snow Manager or run
`sudo systemctl start bootc-update-stage.service`. Manual `brew update`
and `brew upgrade` also still work. To update features now, use Snow Manager
or run `sudo updex features update`. Manual updates can use metered data.
If the connection is always marked metered, use manual updates or switch
to an unmetered connection; these timers will not force downloads. This is
not a system-wide data limit: firmware metadata refresh still runs, and
Snow Manager fetches Homebrew's list when opened.

To return to the previous deployment:

```bash
sudo bootc rollback
sudo systemctl reboot
```

For bootc migration-specific backup and failure guidance, see the
[nbc to bootc migration runbook](nbc-to-bootc-migration.md). The native image,
partition, update, and boot contracts are retained as history in
[Native A/B Contracts](native-ab-contracts.md).

### Type in Japanese, Korean or Simplified Chinese

On Snow and Snowfield, open **Settings → Keyboard → Add Input Source**.
Choose **Japanese (Mozc)**, **Korean (Hangul)** or **Chinese (Intelligent
Pinyin)**; use the **⋮** button to search for a language if it isn't listed.
Use **Super+Space** to switch between added sources.

Mozc and Hangul start in Latin mode when first used:

- **Japanese (Mozc):** Open the top-bar input menu and choose **Input Mode
  (A) → Hiragana**. Choose **Direct input** in the same submenu to go back.
- **Korean (Hangul):** Press **Shift+Space** to toggle between Latin and
  Hangul while the Korean source is active.

### Fingerprint readers

Snow, Snowfield and Sundog include fprintd and libfprint for supported readers.
Enroll a fingerprint in the desktop's user settings or with `fprintd-enroll`.
The GNOME login and lock screen and the Plasma lock screen have fingerprint
PAM configurations. Reader support depends on the device; check the
[libfprint supported devices list](https://fprint.freedesktop.org/supported-devices.html)
against the installed library version.

The Debian fingerprint profile is not enabled in `common-auth` by default.
Administrators may opt in with `sudo pam-auth-update --enable fprintd` and
remove that profile with `sudo pam-auth-update --remove fprintd`. This changes
authentication for services that use `common-auth`, including sudo, polkit,
TTY and SDDM login. Keep a password available. Fingerprints do not unlock
encrypted disks, and a fingerprint login may not unlock the desktop keyring
or wallet.

Enrollment data is stored on the device or in `/var/lib/fprint`, depending on
the reader, and is not part of the image. Check the device's behavior before
disposing of it or transferring it to another user.

### Printers

Add a printer from the desktop's printer settings. Driverless (IPP Everywhere)
printers need no driver. Snow and Snowfield also include the Brother laser
(brlaser), Epson ESC/P-R and foo2zjs drivers for printers that need one.
Printers that need downloaded firmware (HP LaserJet 1000, 1005, 1018, 1020,
P1005-P1008, P1505) don't work on Snow.

### Share a scanner on the network

The image presets leave scanner sharing off on new Snow, Snowfield, Floe
and Sundog installs. This is a first-boot default, not a change to your
scanner sharing settings on routine image updates.

To share a scanner, list the computers you want to allow in
`/etc/sane.d/saned.conf`, then run `sudo systemctl enable --now saned.socket`.
This is for network sharing, not for scanning from the computer the scanner
is connected to.

### Pair a phone on Snow

Snow and Snowfield include GSConnect. To turn it on for your account, run
`gnome-extensions enable gsconnect@andyholmes.github.io` in your GNOME session.
Then open **GSConnect → Mobile Settings** in Quick Settings. Open KDE Connect on
your phone on the same local network, select your computer, and accept the
pairing request. If you have disabled extensions globally, turn them back on
first. If the GSConnect tile is off, turn it on too.

Mobile Settings may still show **Browser Add-Ons** links. Ignore them: Snow
does not ship the browser helper those add-ons need. Phone pairing does not
require a browser add-on.

While on, GSConnect normally binds UDP and TCP port **1716**. If the TCP port is
busy it can use TCP **1717–1764**; transfers can listen on TCP **1739–1764**.
Snow does not configure a firewall for this. Turn the tile off or run
`gnome-extensions disable gsconnect@andyholmes.github.io` to close the image
service and its listeners without signing out. While GSConnect is on, it stays
connected when you lock the screen by default. Turn off the keep-alive setting
in Mobile Settings to disconnect on lock instead.

The image does not register GSConnect as an `sms:` or `tel:` handler or add a
GSConnect entry to Files or the app grid. A link goes to another installed
handler if there is one; otherwise the calling app reports no handler or offers
an app chooser. A previously saved choice for GSConnect may fail to open while
it is off; pick another handler if needed.

Upgrades do not remove copies installed into your home directory, their
activation files, or saved extension settings. A saved GSConnect enable choice
can still take effect; a user copy or its leftover activation files can also
override the image's copy. The off/listener guarantee applies only to the
image-provided service. To switch from a manual install, disable and remove
that copy and its leftover user activation files, then sign out and back in
before enabling the image copy.

## Try the next Debian release (forky)

Each bootc product also has a forky stream: the same composition, built on
Debian testing (forky, `VERSION_ID` 14) instead of trixie
([ADR-0037](adr/0037-build-forky-as-a-second-suite.md)). It is a preview: trixie
stays the default, and forky has no support claim. Debian testing changes every
day, so a forky image can break where the trixie image does not. Forky Snow,
Floe and Sundog carry the Debian testing kernel. Their trixie images can
also carry that kernel when it is newer than the trixie-backports kernel.
Snowfield carries the linux-surface kernel and is untested on Surface
hardware on both suites.

Switch a running system to the forky stream of its product with
`snosi-stream`, then reboot
([ADR-0042](adr/0042-switch-the-bootc-stream-with-snosi-stream.md)):

```bash
sudo snosi-stream                # show the product, the followed image and the stream
sudo snosi-stream forky          # switch to :forky, then print the reboot step
sudo snosi-stream forky --reboot # switch to :forky and reboot in 1 step
```

Before pulling an image, `snosi-stream` names the stream and says the download
can take several minutes.

`snosi-stream` is the supported way to move a machine between the 2 streams of
its own product. It pulls the image with Podman under the strict update policy
in `/usr`, takes the run lock of `bootc-update-stage` while it works, and
stages the deployment locked: it checks the staged digest and unlocks the
deployment only then. The pull fails if the image is not signed with the
Frostyard key, and a failing step stops the command, so it never switches to an
older local copy of the image and it reboots only after a successful switch or
rollback. An argument other than `forky`, `trixie` or `--reboot` is a usage
error, and so is `--reboot` without a stream.

If bootc fails while it stages the image (for example with an
`Input/output error` after kernel `fs-verity ... FILE CORRUPTED` lines,
[#1130](https://github.com/frostyard/snosi/issues/1130)), `snosi-stream`
reads `bootc status` again and says what it found. When nothing was staged,
the machine still follows its old image and you can run the same command
again; `journalctl -k -g fs-verity` shows the kernel side. When a
download-only deployment was left staged, it names
`bootc-update-stage.service` as the repair.

On older images without `snosi-stream`, pull the image with Podman under
the strict update policy first, then switch from local storage. A direct
`bootc switch` from the registry fails on these images (see
[NBC to bootc migration](nbc-to-bootc-migration.md#7-how-updates-behave-after-migration)),
and it would read the system policy, which root overrides can replace
([ADR-0025](adr/0025-scope-strict-container-policy-to-bootc-updates.md)):

```bash
sudo podman pull --signature-policy /usr/lib/snosi/containers/bootc-policy.json \
  ghcr.io/frostyard/<product>:forky &&
sudo bootc switch --transport containers-storage ghcr.io/frostyard/<product>:forky &&
sudo systemctl reboot
```

Replace `<product>` with `snow`, `snowfield`, `floe` or `sundog`. The pull
fails if the image is not signed with the Frostyard key, and the `&&` chain
then stops: the switch never uses an older local copy of the image, and the
system reboots only after a successful switch. After the reboot,
`sudo bootc status` shows the `:forky` image, and `bootc-update-stage.timer`
stages new forky images from that tag. They apply at the next reboot, as on
trixie.

Sysexts follow the suite. At the first boot after a switch,
`updex-suite-switch.service` (ordered before `updex-update.service`) links
each enabled feature to the sysext built for the running suite: file names
with `_14_` on forky and `_13_` on trixie. `sunshine` and `himmelblau`
(Microsoft Entra ID login) are built only on trixie, so on forky these features
have no image. Do not switch a machine that needs `himmelblau` to log in.

Forky publishes only when the build advances the source commit or refreshes the
same source with a newer image version. It moves `:forky` after trixie's checks
pass, unless a maintainer has held it ([ADR-0076](adr/0076-advance-forky-without-waiting-for-main.md)). These checks do
not boot the image, so an image can pass them and still fail on your machine. Do
not follow a `forky-<timestamp>` tag: it always names the same image. A maintainer
can move `:forky` back to an earlier image. That does not repair a machine that
already staged or booted a bad image: use the rollback below on that machine.

To go back to the deployment you switched from, before you make other changes:

```bash
sudo bootc rollback &&
sudo systemctl reboot
```

To return to the trixie stream later, run `sudo snosi-stream trixie`. It runs
`bootc rollback` itself when the pulled image is still the rollback deployment,
because bootc refuses that switch, and otherwise it switches to `:latest`.
If `snosi-stream` says the rollback is set but writes to disk could not be
confirmed, restart normally; do not force the computer off
([ADR-0083](adr/0083-flush-the-boot-partition-after-a-stream-rollback.md)).

On older images without `snosi-stream`, first look at `sudo bootc status`. If
the trixie image you want is still the rollback deployment, use the
`bootc rollback` above: bootc refuses to switch to an image with the same
fs-verity digest as the rollback deployment. In every other case, pull and
switch to `:latest`:

```bash
sudo podman pull --signature-policy /usr/lib/snosi/containers/bootc-policy.json \
  ghcr.io/frostyard/<product>:latest &&
sudo bootc switch --transport containers-storage ghcr.io/frostyard/<product>:latest &&
sudo systemctl reboot
```

`/var`, with the home directories, is shared by every deployment, so it stays
across a switch and a rollback in both directions. An application that
upgraded its data in `/var` or in your home directory on forky can fail to
read that data on trixie. The GNOME file index is one example: after a move
back to trixie, `localsearch-3.service` can stop with "Database version is too
new". Reset the index as your own user, without `sudo`, and restart the service.
It then builds a new index; your files stay as they are:

```bash
localsearch reset --filesystem
systemctl --user restart localsearch-3.service
```

Your files are not touched. The index is built again in the background.

`/etc` is per deployment: a switch carries your
local `/etc` changes into the new deployment, but a rollback boots the older
deployment's `/etc`, without the changes you made after the switch. Back up
your configuration before you switch or roll back.

After a switch to forky, the notice "Some system settings differ from Snow's defaults"
can appear even if you changed nothing. Read `/var/lib/snosi/etc-drift.report`.
If it lists nothing that you changed, you can close the notice.

Known issue: an upstream btrfs fs-verity defect can log `FILE CORRUPTED`
lines that a re-read corrects ([#1130](https://github.com/frostyard/snosi/issues/1130)).
It was also reproduced on Debian 7.3.5 ([#1386](https://github.com/frostyard/snosi/issues/1386)).
Debian lists the fix in 7.3.8-1. Trixie builds of Snow, Floe and Sundog
exclude Debian kernel versions 7.2.11–7.2.15 and 7.3.3–7.3.7.
The linux-surface kernels `7.2.15-1-surface` and `7.3.4-1-surface` are also
affected. Check the running version with `uname -r`: the defect depends
on the kernel version, not the stream the machine follows.
