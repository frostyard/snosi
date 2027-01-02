# Snosi architecture overview

Decision records: [ADR-0001](../adr/0001-var-factory-state-outcome-maps.md)
(`/var` outcomes), [ADR-0005](../adr/0005-profiles-as-transport-kernel-selectors.md)
(composition), [ADR-0011](../adr/0011-mkosi-bootstrapped-and-pin-shared.md)
(mkosi pin), and [ADR-0018](../adr/0018-remove-native-ab-and-nbc-lanes.md)
(bootc-only output). Native A/B mechanisms are recorded in
[prototype history](../native-ab-prototype-history.md), not this living design.

## Products and installation

Snosi builds four Debian Trixie bootc OCI products with mkosi:

| Profile | Purpose | Kernel |
| --- | --- | --- |
| `snow` | GNOME workstation | newer Debian kernel (trixie-backports or Forky) |
| `snowfield` | GNOME workstation for Surface devices | linux-surface |
| `floe` | Headless server with Podman | newer Debian kernel (trixie-backports or Forky) |
| `sundog` | KDE Plasma Wayland workstation | newer Debian kernel (trixie-backports or Forky) |

Firn's `shared/firn-installer/catalog.json` offers exactly these four bootc
choices. **Snowfield is untested on representative Surface hardware.** Its
catalog gate was waived, not passed. Snow, Floe and Sundog
have VM fresh-install PASS evidence from minideb lab runs (2026-10-24/25; see
[testing](testing.md)).
This does not prove secure update/rollback.
For the secure-bootc support and recovery boundary see
[operations](../bootc-secure-operations.md). Firn's ISO is published under
`isos/native/v1/`; the native-named URL does not offer an A/B product.

## Composition and output

The root `mkosi.conf` declares `base` plus sysext dependencies. Each
`mkosi.profiles/<product>/mkosi.conf` clears that inherited list with
`Dependencies=` then adds `Dependencies=base`; otherwise each profile would
rebuild every sysext. The four profiles include
`shared/packages/bootc/mkosi.conf`, `shared/bootc-secure/mkosi.conf`, a
product composition under `shared/composition/`, its kernel fragment under
`shared/kernel/`, and `shared/outformat/image/mkosi.conf` for directory
output. Snowfield shares Snow's composition with the Surface kernel. Sundog
uses its own KDE composition. mkosi accumulates list settings in `Include=`
order; inspect `mkosi summary` and run `check-profile-dependencies.sh` when
changing profile includes. `shared/composition/var-audit.finalize` applies
per-product `/var` outcome maps (ADR-0001).

Snow and Snowfield set the factory GDM logo in `/etc/gdm3/greeter.dconf-defaults`
at image build time. The Snow Linux wordmark uses SVG outlines, so it does not
depend on the installed fonts. Trixie and Forky GDM compile this file via
`/usr/share/gdm/dconf/90-debian-settings` at startup; Snow does not ship a later
logo override. Administrators can set `logo` under `[org/gnome/login-screen]`
in the same file (use `logo=''` to hide it). Bootc carries locally edited
files forward on update, even if the edit was to another greeter setting.
No login policy changes. GNOME Settings uses a separate, package-configured
vendor emblem for its About page: Snow replaces that one link in the image
with the existing wordmark outlines tinted for both light and dark Settings.
Other Debian vendor-logo alternatives are unchanged.

Firn seeds the first account's home from `/etc/skel`. Snow and Snowfield put
the Snow snowflake in `/etc/skel/.face` instead of the Debian swirl.

Snow and Snowfield support the screen-reader switches in both GDM and the
GNOME session. Their package set explicitly supplies the AT-SPI accessibility
bus (at-spi2-core), Orca and speech-dispatcher, since Recommends are disabled.
Validate activation and a consumer with `python3 test/live/snow-accessibility.py`
in each fresh session, then exercise Orca with the screen-reader switch.

Snow and Snowfield mount a separate writable tmpfs at `/media` for Trixie
UDisks, so Files sees each drive once; Forky UDisks uses `/run/media` instead.

Snow and Snowfield select the IBus engines Mozc, Hangul and Intelligent Pinyin
on both suites. The Snow extra tree masks Debian's Mozc initial-setup
launcher rather than writing the user's input sources
([ADR-0084](../adr/0084-ship-opt-in-cjk-input-engines.md)).

## Snow Files thumbnails

Snow and Snowfield use Debian's `ffmpegthumbnailer` for video and `poppler-utils`
for PDF rendering. Image-owned thumbnailer commands reject oversized or broken
inputs, render asynchronously through Files and leave no partial output. The
PDF path is a headless Poppler command, not Evince or Papers, so the image does
not add another visible Document Viewer. The thumbnail providers change no
Nautilus setting: Files retains its own remote-location policy, and existing
image thumbnails are left to their existing providers. See
[ADR-0070](../adr/0070-render-files-video-and-pdf-thumbnails.md) for the package
sizes, limits and rejected alternatives, and the
[testing design](testing.md#snow-files-video-and-pdf-thumbnail-validation) for
the VM handoff.

## Snow Files and file chooser sorting

Snow and Snowfield set `sort-directories-first=true` in GTK 3's
`org.gtk.Settings.FileChooser`. GTK 4's `org.gtk.gtk4.Settings.FileChooser`
already defaults to true on both suites, so it needs no override. On its first
start, Files copies the GTK 3 value into its GTK 4 setting. Files and both GTK
file pickers therefore list folders first for new accounts.

There is no migration for accounts that have already opened Files: their
stored GTK 4 value is left unchanged, including an old off value. If you have
used Files before, turn on **Sort Folders Before Files** in Files' preferences
yourself. Stored GTK 3 and GTK 4 choices otherwise win over these factory
defaults; the image rewrites no user setting.

Sundog explicitly selects Plasma's executable helpers, settings and editors,
System Monitor, Hunspell English spelling, Dolphin preview plugins, wallet
management, GTK appearance/Preview integration, Thunderbolt controls, Info
Center's probe tools, and offline Help. Selective recommendations are required
because mkosi builds with Debian Recommends disabled. Plasma's autoloaded
`gtkconfig` module manages XSettings; package composition needs no additional
session service. Gwenview, Okular, KCalc and Skanpage are not native: they
come from Sundog's core Flatpak set, which Firn offers enabled by default.
The image keeps their host-side support explicit: `kimageformat6-plugins`
for native Qt image formats and `libsane1` for scanner udev rules.

The [desktop-completeness plan](../plans/2026-10-05-sundog-desktop-completeness-plan.md)
records artifact and VM package validation, followed by the
[Flatpak-defaults plan](../plans/2026-10-05-sundog-flatpak-defaults-plan.md).
Each product's core Flatpak set is published as an image label and shipped
at `/usr/share/frostyard/<IMAGE_ID>.core-flatpaks.json`; see
[integration contracts](../integration-contracts.md#core-flatpak-sets).
Nothing migrates existing installs or reconciles installed Flatpaks with a
changed set.

Image builds run BuildScripts, PostInstallationScripts, FinalizeScripts and
PostOutputScripts; details and package relocation rules are in
[build pipeline](build-pipeline.md). The default mkosi tools tree has a
separate package-manager sandbox (`mkosi.tools.sandbox/`) from the target
image (`mkosi.sandbox/`).

`/usr` is immutable; `/etc` is managed across bootc deployments and `/var`
persists. A true first boot starts with `/etc/machine-id` set to
`uninitialized`. Presets recreate build-time enablement links in `/etc`;
the shipped policy is recorded in
`/usr/share/snosi/enablement-manifest.txt`. Runtime units must not remove
image-shipped `/etc` paths or self-disable: use a `/var` run-once marker.
`check-runtime-etc-guard.sh` and `check-required-by-guard.sh` enforce the
runtime mutation and `.requires/` bans. `snosi-etc-diff` reports drift
against the booted deployment's pristine `/etc`, with an optional restore
operation; the bootc path bind-mounts `/` to see below the live `/etc` mount.
`--restore` replaces a named file or symlink with the image version. For a
named directory it restores only ownership and permissions, leaving any
children intact. If a restore step fails, the command reports failure and
continues with any remaining paths. The boot-time drift service retains its
last report and hash if the diff fails; it only clears them after a successful
check finds nothing to report.
`check-user-tmpfiles-guard.sh` checks tracked source paths and rule contents,
not target mappings, build output or package files. It rejects paths at or
under `usr/lib/user-tmpfiles.d` and rules under any `user-tmpfiles.d/` that
name `.config/containers`. It keeps the retired per-user policy deleted: it
also fails if that rule moves to a `user-tmpfiles.d` directory that systemd
reads, where it would hide `/etc/containers/policy.json`; see [the policy-scope plan, Phase 3](../plans/2026-10-29-container-policy-scope-plan.md#phase-3--retire-rootless-provisioning-done).

All products use base's zram swap policy: LZ4 compression, half of RAM capped
at 4 GiB. The generator package and configuration have one owner in base.
An empty `/etc/systemd/zram-generator.conf` disables the vendor default;
administrators can instead override its size/compression there. Run
`python3 test/live/zram-policy.py` after a fresh boot and image update to
check the active swap unit, device size and algorithm. Rolling back to an
image without the generator stops creating zram on the next boot.

## Secure composition and boot experience

The secure fragment uses an isolated, low-priority Forky APT source for a
coherent systemd family. It ships schema-1
`shared/bootc-secure/tree/usr/lib/snosi/bootc-secure.json` for Firn and
protected assembly. `build-images.yml` verifies the supplied public MOK and
PCR identities against `shared/native-ab/keys/`; the keys stay there because
external bootc lab lanes fetch them from snosi main. Private signing keys
must never enter an image. The daily Forky sentinel is
`shared/download/forky-versions.json`; changing it requires the bwrap
bootc/libostree build-root compatibility check, the dracut GPT-auto udev
rule check, and the NvPCR mask check (see `AGENTS.md`).

Snow and Snowfield carry the Snow Plymouth theme at
`shared/snow/tree/usr/share/plymouth/themes/snow/`. The
`shared/snow/tree/usr/lib/systemd/system/plymouth-start.service.d/10-wait-drm.conf`
drop-in waits with bounded timeouts for `/dev/dri/card0` and `/dev/fb0`:
Plymouth otherwise races DRM discovery or the fbcon handoff. The splash
arguments `splash quiet` are sealed into the UKI command line of every
product that ships Plymouth (Snow, Snowfield, Sundog;
[ADR-0033](../adr/0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md)). For persistent custom arguments,
[`snosi-kargs`](../snosi-kargs.md) signs a global ESP addon measured into PCR
12, outside signed-PCR-11 LUKS unlock policy.

## Snow menu

On Snow and Snowfield, the snowflake's main menu offers **All Apps** (GNOME's
app grid), **Snow Manager**, **Settings**, **App Store**, **Files**,
**Terminal**, **Help** and **About**. Snow disables the hot corner and Logo
Menu hides the Activities button by default, so keep **All Apps** in the menu.
Launchers depend on the target app or command being available. With the default
App Store setting, the menu opens an installed Bazaar, including a per-user
copy, without installing it. Help opens the Snow documentation when a browser
handles HTTPS links.

Bold Brew, DistroShelf, Extension Manager and System Monitor no longer appear
in the menu; their app distribution is unchanged. The update does not edit
saved menu settings. The removed items' keys remain in the schema but no
longer affect the menu.

## Snow terminal

Snow and Snowfield use the native Igloo package on Forky and keep Ptyxis
on Trixie ([ADR-0056](../adr/0056-use-igloo-on-forky-snow.md)). On Forky,
**Terminal** in app search and the dock, the default Logo Menu **Terminal**
command, the Bold Brew desktop launcher and the factory Ctrl+Alt+T shortcut
lead to native Igloo. Files offers the packaged Igloo action for the current
folder or a single selected folder if it has a local filesystem path. This
includes mounted network folders exposed through GVfs FUSE; the action
is absent for locations without a local path.

Each suite has one overridable factory Ctrl+Alt+T default:
`/usr/bin/ptyxis --new-window` on Trixie and
`/usr/bin/igloo-terminal --new-window` on Forky. The shortcut reaches new and
existing accounts that have not set a custom shortcut list. Any existing list,
including an empty one, suppresses the factory list; the image rewrites no user
shortcut. Shortcuts that call `ptyxis` run Ptyxis directly on Trixie and still
work through the command alias on Forky. Replacing Ptyxis also drops its
`xdg-terminal-exec` dependency from the Forky image; Igloo still provides the
separate `x-terminal-emulator` alternative.

The dock keeps the desktop ID `org.gnome.Ptyxis.desktop` on both suites,
so it need not rewrite an explicit pin to that ID or re-pin an unpinned
favorite. Bootc rollback selects the older launcher, command and image
defaults without touching user settings. An explicit user command that
names only `igloo-terminal` is not portable back to a Ptyxis image.

An installed Igloo Flatpak is not removed or changed. The Snow launchers
invoke the native executable, not `flatpak run`. For an explicit Flatpak launch, use
`flatpak run org.frostyard.Igloo` after quitting native Igloo. Quit the
Flatpak before using the native launchers again: ordinary launches can
activate the instance that already owns `org.frostyard.Igloo` on the
session bus instead of starting the other build. This is coexistence on
disk, not supported concurrent use of two independent Igloo instances.

### Optional command-line setup

The Snow image tree carries the inert Bash, Zsh and Fish loader and snippets
defined in the [shell setup contract](../specs/shell-setup.md) and
[ADR-0064](../adr/0064-opt-in-to-shell-setup-with-links.md). Snow and Snowfield
share them; they require one marked line in the user's shell startup file
and exact per-tool links. An image update does not add the line. When the
line is present, extra links can add Nerd Font icons to Snow's own Starship
fallback and eza alias ([ADR-0082](../adr/0082-offer-opt-in-terminal-icons.md)).

## Linux machines with nsl

Snow and Snowfield include `/usr/bin/nsl` on Trixie and Forky
([ADR-0063](../adr/0063-ship-nsl-in-snow-and-snowfield.md)).
nsl updates with the image; no `apt install` or Homebrew install is needed
on these images. Run `/usr/bin/nsl doctor` to check access to the host's VM
devices and [create a machine](https://frostyard.github.io/nsl/getting-started/first-machine/).
On Forky you can also open machines in Igloo (shown as **Terminal**).
Trixie's built-in Ptyxis does not have nsl integration.

### Switch from Homebrew

If you already installed nsl with Homebrew, it can still come first on PATH.
Run `/usr/bin/nsl doctor` to check both copies. Save your work and close
machine shells and windows. As each affected user, in your normal desktop
session with the same nsl state and XDG settings as before, run:

```sh
/usr/bin/nsl migrate-to-system
```

It stops the user's nsl VMs and helpers and repoints matching menu entries
to the system binary without moving machine data. If it fails, fix the
reported problem and retry before removing the cask. A successful run can
leave some menu entries unchanged. Look in
`${XDG_DATA_HOME:-$HOME/.local/share}/applications` for nsl `.desktop` files
whose `Exec` or `TryExec` still points to a Homebrew nsl path.
Once the handoff succeeds for every affected user, remove just the nsl cask:

```sh
brew uninstall --cask frostyard/tap/nsl
```

Open a new terminal and confirm `command -v nsl` reports `/usr/bin/nsl`.
Then refresh those entries with `nsl app add -m NAME APP`.
The [nsl handoff guide](https://frostyard.github.io/nsl/getting-started/install/#switch-from-homebrew-to-a-system-install)
explains how to refresh skipped entries and SSH configuration, and how to
restore the cask and refresh launchers if a rollback drops the system binary.
Homebrew itself and the nsl cask remain available.

## Snow printing

Snow and Snowfield print to driverless (IPP Everywhere) printers through
`ipp-usb` and `cups-filters`. They also select `printer-driver-brlaser`
(Brother laser), `printer-driver-escpr` (Epson ESC/P-R) and
`printer-driver-foo2zjs` in `shared/packages/snow/mkosi.conf` for printers
that need a model-specific driver; all three packages exist on trixie and
forky. CUPS lists their driver helpers and driver files when adding a printer.
hplip is left out (forky has no hplip package). The selected drivers add no
service or port. Printers that need downloaded firmware (HP LaserJet 1000,
1005, 1018, 1020, P1005-P1008, P1505) don't work on Snow.

## Snow GTK theme

Snow and Snowfield ship the Snow theme, built only from the colour tokens of
frostyard/core's design system
([ADR-0034](../adr/0034-snow-gtk-theme.md)). Its GTK stylesheets are under
`usr/share/themes/` in `shared/snow/tree` and, for what differs per suite,
`shared/suite/{trixie,forky}/snow-tree`:

| Layer | File | Reaches |
|---|---|---|
| GTK 3 theme | `Snow/gtk-3.0/gtk.css` | GTK 3 apps in both styles; `Snow-light` imports it |
| GTK 4 theme, trixie, dark style | `Snow/gtk-4.0/gtk.css` | GTK 4 apps without libadwaita (GTK's dark built-in theme) |
| GTK 4 theme, trixie, light style | `Snow-light/gtk-4.0/gtk.css` | the same apps (GTK's light built-in theme) |
| GTK 4 theme, forky | `Snow/gtk-4.0/gtk.css` | the same apps (GTK's built-in theme, which follows the style) |
| Libadwaita colours, forky | `Snow/libadwaita/gtk.css` | Native apps with the user import, in normal-contrast dark style |

Trixie's GTK 4.18 reads only `gtk-theme` for these apps, so the user service
`snow-gtk-style.service` sets it to `Snow-light` while `color-scheme` is not
`prefer-dark` and the theme is not locked, and resets it otherwise and when it
stops. It reads through the session's dconf profile and writes only to
`service-db:shm/snow_gtk_style`, a dconf database in `XDG_RUNTIME_DIR` that
`/etc/dconf/profile/user` reads last: any theme choice by the user or an
administrator wins, and nothing persists
([ADR-0049](../adr/0049-switch-the-gtk-theme-with-the-desktop-style.md)).

Libadwaita ignores `gtk-theme`. On trixie it uses stock colours in both
styles; the import target is comment-only and skel ships no user stylesheet
([ADR-0048](../adr/0048-let-libadwaita-follow-the-desktop-style.md)). Forky
seeds `/etc/skel/.config/gtk-4.0/gtk.css` with one line importing
`/usr/share/themes/Snow/libadwaita/gtk.css`. Its version of the target restores
Snow's blue in dark style at normal contrast; light style and high contrast
stay stock, and the user's accent applies in every style
([ADR-0068](../adr/0068-restore-snow-blue-in-forky-dark-style.md)). Existing
homes are unchanged: an old import still works on both suites, and an
account without it keeps stock colours. Flatpak apps still receive the
colour-scheme and accent settings through the portal.

The portal also reports the GTK 3 theme name, but a Flatpak cannot load
Snow's host stylesheets. Snow and Snowfield ship stock Adwaita aliases for
`Snow` and `Snow-light` in `/usr/share/snow/flatpak-gtk-themes/x86_64/3.22`.
`snow-flatpak-gtk-themes.conf` links the architecture directories under
`/var/lib/flatpak/extension`; user and system apps find them through
Flatpak's `org.gtk.Gtk3theme` extension point. The aliases are not installed
Flatpak refs. They import runtime resources only, so LibreOffice can select
the right variant without changing native appearance. Other theme names
still work normally. A manually installed theme of the same name with
ordinary priority overrides the alias on Flatpak 1.16.6; unusual extension
priorities can reverse that order
([ADR-0069](../adr/0069-provide-stock-gtk-3-fallbacks-in-flatpak.md)).

The theme defaults in `zz0-01-snowlinux-desktop.gschema.override` are
`color-scheme='prefer-dark'`, `gtk-theme='Snow'`, `accent-color='blue'` and
the font `Inter Variable 11` from `fonts-inter-variable`.

The wallpaper is a day/night pair in `shared/snow/tree/usr/share/backgrounds/snow/`:
`snow-l.svg` for the light style (`picture-uri`) and `snow-d.svg` for the dark
style (`picture-uri-dark`, so the default). `gnome-background-properties/snow.xml`
lists the pair as "Snow" in Settings. `artwork/wallpaper/generate_snow_wallpaper.py`
writes both SVGs from the hero series' ridge geometry
(`artwork/hero/generate_hero_backgrounds.py`) on a 3:2 canvas, painted
only with design tokens. Regenerate them with that script; never edit them
by hand.

`test/fixtures/frostyard-design/colors.css` is the sha256-pinned copy of
core's tokens. `test/snow-gtk-theme-test.py` rejects:

- a theme colour or wallpaper paint that is not a token;
- a missing or active import target on trixie, or a palette rule outside
  normal-contrast dark style or a pinned accent on forky;
- on trixie, a `Snow-light` theme or style service that is missing, does not
  follow the style, or could write to a user's own settings; on forky, a GTK 4
  theme that does not follow the style, or any part of that service;
- a GTK 4 stylesheet in shared or trixie skel, or anything other than the
  one-line import in forky's skel stylesheet;
- a font setting whose package is missing;
- a wallpaper SVG that differs from the generator's output, or that
  `snow.xml` and the gschema defaults do not name.

To change a colour, change the token in core first, copy the file again,
update the pin and regenerate the wallpaper.

## Default applications

Snow ships `shared/snow/tree/etc/xdg/gnome-mimeapps.list`, whose `/etc/xdg`
copy supplies these system defaults. Nothing in an existing package supplies
that path, so this file does not replace a package conffile.

- `mailto:` uses `org.mozilla.thunderbird_esr.desktop` when Thunderbird is
  installed; otherwise GIO keeps the existing mail handler.
- `.flatpakref`, `.flatpak`, and `appstream:` use
  `io.github.kolunmi.Bazaar.desktop`. Bazaar and the archive app File Roller
  are core Snow apps in [`flatpaks/snow.json`](../../flatpaks/snow.json).
- FLAC (`audio/flac` and its `audio/x-flac` alias) uses
  `org.gnome.Decibels.desktop` when Audio Player is installed; otherwise GIO
  keeps the existing handler. Audio Player is also a core Snow app in
  [`flatpaks/snow.json`](../../flatpaks/snow.json). The explicit names matter
  because Firefox declares `audio/flac`, while Audio Player declares the
  `audio/x-flac` alias rather than that canonical type.
- ZIP, 7z, RAR, and TAR MIME types use `org.gnome.FileRoller.desktop`.

Snow does not associate `.flatpakrepo` with Bazaar. On Trixie before this table,
ZIP and `.tar` both open in Files. An existing
`~/.config/mimeapps.list` choice always has higher precedence.

Separately, Snow and Snowfield offer AppImage help
([ADR-0071](../adr/0071-offer-appimage-help-on-snow.md)). The
`80-snow-app-install-help` user environment generator appends
`/usr/share/snow/app-install-help` to `XDG_DATA_DIRS`. Its
`applications/mimeapps.list` adds associations for both exact AppImage MIME
variants and sets no defaults. GIO checks exact associations before parent
types, so both AppImage variants open help instead of Debian's Disk Image
Mounter. Regular ISOs still open in Disk Image Mounter. Earlier exact
associations and saved choices still win: Gear Lever claims only type 2,
so installing it leaves type 1 on help. `test/default-apps-test.sh` checks
these cases in an isolated GIO fixture. The window does not run the file and
only opens Bazaar on request.

The same window also covers `.deb` downloads
([ADR-0074](../adr/0074-offer-download-help-for-debian-packages.md)). Snow's
`/etc/xdg/gnome-mimeapps.list` sets the Debian package default ahead of
Debian's File Roller default. Both suites include `python3-gi` for the
opener. It forwards `.deb` files to an eligible exact-type handler other
than File Roller if one is installed, even if it is not set as the default.
If no eligible handler is found or its launch fails, it shows help without
passing the download to the window. File Roller stays in Open With, saved
defaults still win, and ordinary archive associations and APT are unchanged.

For recognized Windows programs
([ADR-0077](../adr/0077-offer-download-help-for-windows-programs.md)), Snow
sets the `application/x-msdownload` default and lets PE, DOS and NE inherit
it, including recognized `.dll`, `.sys` and `.efi` files. They show help
unless the opener hands off to Bottles, which asks before running a program.
Batch files and shortcuts also use the opener; MSI does not. If Bottles
cannot handle a `.bat` or `.url`, the opener asks GIO for the `text/plain`
default (normally Text Editor) before showing help. It does not hand those
files to Wine. Wine and File Roller remain in Open With where they claim the
type. Explicit defaults for the file's type still win. All handoffs through
this opener keep the caller's startup metadata using GIO, so a running app
that supports startup notification can use it to request focus. When the
window opens for a Windows program or shortcut, it also says that the file is
made for Windows, so Snow did not run it. The opener passes that fact without
forwarding the file; help for Debian packages, AppImages and `.bat`/`.url`
files that find no text app keeps the original text.
See the [VM checks](testing.md#snow-app-downloads).

### Overview search providers

Flatpak exports mark search providers `DefaultDisabled=true`. Snow's vendor
override therefore lists only `io.github.kolunmi.Bazaar.desktop` and
`org.gnome.Calculator.desktop` in `org.gnome.desktop.search-providers`
`enabled`; it sets no other search-provider key. These are defaults, not a
write to an account's dconf database. An account's explicit `enabled` value,
including an empty list, overrides this default; its other search settings are
unchanged. GNOME Shell ignores an enabled ID when its provider is not installed.
On a new account, enabling Bazaar's provider does not by itself populate
results: the store must be opened once and finish loading before store apps
show up; merely opening and closing it is not enough. Calculator answers work
immediately. Bazaar results are as old as the store's last refresh.

## Automatic Flatpak updates

Snow and Snowfield check for Flatpak updates in the background while you
are signed in to the desktop. No check runs in the greeter or when the
session type cannot be confirmed. `snow-flatpak-update.timer`
first runs about 15–30 minutes after sign-in, then tries again roughly every
6 hours. It checks your per-user installation and the default system-wide
installation without asking for a password. A per-user app can keep using
its system-wide runtime. The updater leaves sandbox access changes and
updates it cannot verify for manual review in Bazaar. An app can move to a
new runtime automatically when the update does not change sandbox access.
The updater can install the new runtime and the app or runtime extensions
it needs. Flatpak may remove an unpinned runtime made unused by the update
if it is end-of-life or eligible for automatic cleanup. If removal fails,
the update stays installed and the old runtime can be cleaned up later.
Runtimes that Flatpak pins when you install them directly are kept. If
your account is not an administrator (in the `sudo` group), a system-wide
app that needs a new runtime or extension is left for review in Bazaar
without downloading the update. This includes moves where only an
extension is missing. Per-user apps and system moves with all dependencies
already installed are not subject to this limit. If system policy still
denies a runtime install, the updater points you to Bazaar instead of
prompting for authorization. A change to downloaded app data alone does not
need approval. The review notice does not repeat while the held updates
are unchanged. Already running apps are not restarted. NetworkManager's
metered status pauses the background check, not manual updates in Bazaar
or Snow Manager. A missing, unknown or failed network status query does not
pause it.

The app store does not show a switch for Snow's background updates. If you
previously enabled Bazaar's own **Automatic** updates, its updater stays
enabled and its choice remains visible until you select **Manual**. Snow
respects a saved **Manual** choice. The background updater does not change
Bazaar's settings.

Snow Manager 0.23.0 added **Update apps automatically** under
**Updates → Flatpak** on images with Snow's timer
([ChairLift #504](https://github.com/frostyard/chairlift/pull/504)). Use the
switch to pause or resume your account's checks without signing out. After
you confirm turning it on, Snow Manager clears any saved Bazaar **Manual**
choice without enabling Bazaar's own updater.

If you do not have the switch, stop future Snow checks from a terminal:

```sh
systemctl --user mask --now snow-flatpak-update.timer
```

If you previously selected **Manual** in Bazaar and want Snow's updates
back, clear the saved choice inside the Bazaar Flatpak. Resetting the key
leaves Bazaar's own updater off; it does not select **Automatic**:

```sh
flatpak run --env=GSETTINGS_BACKEND=keyfile --command=gsettings io.github.kolunmi.Bazaar reset io.github.kolunmi.Bazaar auto-update
```

If you masked the timer, remove the mask and start it in your current session:

```sh
systemctl --user unmask snow-flatpak-update.timer
systemctl --user start snow-flatpak-update.timer
```

Manual checks and updates still work. Other signed-in accounts have their own
settings and can still update shared apps.
See [ADR-0073](../adr/0073-review-flatpak-permission-changes.md) for the
transaction and network checks.

## First login

Snow and Snowfield start chairlift's first run at the first graphical login
([ADR-0028](../adr/0028-first-login-runs-chairlift-first-run.md)). The image
owns the trigger and the app list; chairlift owns the flow and the done
markers. `shared/snow/tree/etc/xdg/autostart/org.frostyard.ChairLift.FirstRun.desktop`
runs `/usr/bin/chairlift-first-run` (from `frostyard-chairlift`), which exits
at once when the user finished the first run or SNOW First Setup before it.
The app picker reads `shared/snow/tree/usr/share/snow/first-run/apps.json`.
Firefox is in the [core Flatpak set](../integration-contracts.md#core-flatpak-sets)
and stays in the picker list as a fallback. The list also offers
`org.mozilla.thunderbird_esr`, not the retired `org.mozilla.Thunderbird` ID.
Changing the list does not migrate existing installs. Snow and Snowfield
select the newest `frostyard-chairlift` APT candidate. The first-login
finalizer checks the assembled image's dpkg database and requires 0.23.0 or
later for Welcome's installed-app detection
([ChairLift #500](https://github.com/frostyard/chairlift/pull/500)).
Sundog and Floe have no first-login app. `shared/composition/first-login.finalize`
fails a build with zero or two first-login entries on Snow or Snowfield, any
on Sundog or Floe, a different `Exec`, or no executable
`/usr/bin/chairlift-first-run`; `test/first-login-trigger-test.sh` checks the
trees, the list shape and the finalize in `validate.yml`. Base ships
`/etc/profile.d/snosi-brew.sh`, which gives non-root login shells the Homebrew
environment when brew is installed.

### Homebrew completion

Snow and Snowfield enable option completion for Homebrew commands on `PATH`
that ship Bash completions. It applies to interactive Bash in both login and
non-login terminals, including Ptyxis on Trixie and Igloo on Forky, without a
change to personal startup files. Interactive Zsh adds Homebrew’s completion
path for the Homebrew owner before reading personal startup files, without
starting completion itself. Fish is unchanged.

The Snow composition adds the Bash hook to the packaged `/etc/bash.bashrc`
after dpkg at build time. The hook skips root, mismatched real and effective
UIDs, POSIX-mode Bash, and systems without Brew. Debian's `bash-completion`
searches the prefix's `share/bash-completion/completions` on Tab; Snow adds
an on-demand fallback for command-named files in `etc/bash_completion.d`
(including lazygit).
If the first Brew Tab loads the framework, Snow saves and restores existing
completion registrations with `complete -p`, without restoring its temporary
default loader. Debian's normal search still takes precedence over the legacy
fallback. This does not depend on the optional shell setup switches, change
`PATH`, or scan either Brew directory at shell startup. An
administrator-customized Bash setup that ignores Debian's site rc or
replaces the default completion loader can bypass the integration.

## Rootless Podman API

Base presets disable eager `podman.service` startup; the socket retains
its package default. A request to `$XDG_RUNTIME_DIR/podman/podman.sock`
activates the API. This applies to Snow, Snowfield, Floe and Sundog.

Before user managers start, a one-time migration removes only the standard
global `default.target.wants/podman.service` vendor link on installs already
using the preset-owned enablement model. The current image manifest must
exclude that link. This is a scoped exception to the runtime etc guard:
the link was created at runtime, not shipped in the booted image.
Masks, custom units/links, per-user choices and socket enablement are
untouched; no preset-all or mass re-enable runs. A deliberately enabled
per-user daemon remains enabled. The marker under `/var/lib/snosi/`
prevents subsequent overrides being undone. Rolling back does not recreate
the removed global link; an administrator can deliberately enable the API
again if needed.

Acceptance requires an actual `curl --unix-socket
"$XDG_RUNTIME_DIR/podman/podman.sock" http://localhost/_ping` returning
`OK`, plus Podman CLI and rootful bootc checks after fresh install/update.
Do not add subordinate IDs to GDM. Isolated socket tests on Podman 5.4.2
and systemd 262 are evidence for the protocol, not proof of all login-time
behavior or of the original FD failure's precise cause.

## Updates and sysexts

The base's `bootc-update-stage.timer` uses Podman for needed pulls under
the strict update policy in
`/usr/lib/snosi/containers/bootc-policy.json`, stages a checked digest without
rebooting, and records `/run/snosi/update-check` and
`/run/snosi/update-staged`. On Snow and Snowfield it also records background
space failures in `/run/snosi/update-space-failure`. The MOTD and desktop
notifiers use recorded state, which can lag manual deployment changes.
`snosi-update-status` uses `update-check` as history and reads live bootc
state for the next boot.
On Snow and Snowfield, the OS, Homebrew and feature (sysext) timers defer
on metered connections without gating manual updates
([ADR-0075](../adr/0075-defer-scheduled-updates-on-metered-connections.md)).
The stager and stream switch share a private overlay download store and run
lock. If a transfer marker remains, the next pull resets the download
cache, not the bootc deployment repository or workload store ([ADR-0079](../adr/0079-isolate-the-os-download-store.md)).
`--pkg-diff` reads an
identity-bound local staged-package sidecar; the shared library at
`mkosi.images/base/mkosi.extra/usr/lib/snosi/staged-packages.sh` retains its
`version=` parser as an API even though the sole shipped producer uses
`digest=`. Details are in [build pipeline](build-pipeline.md).

The base's `snosi-health.timer` (3 minutes after boot, then hourly, at idle
priority) runs `snosi-health`, which records failed image units, failed
stages (the stager's `error_class`), older boots not excluded by the boot-order
check, failed sysext updates
(updex's `last-run.json`), TPM unlock retries, integrity errors, system
crashes (systemd-coredump with `Storage=none`) and frostyard app problems in
`/var/lib/snosi-health/problems.json` and `details.json`. It sends nothing;
only Floe ships the opt-in sender `snosi-health-report`, whose daily timer
posts at most 20 reportable problems and 1 weekly count once the
administrator runs `snosi-health reporting on`
([ADR-0029](../adr/0029-snosi-health-records-problems.md),
[ADR-0030](../adr/0030-floe-sends-problem-reports-with-admin-consent.md),
[integration contracts](../integration-contracts.md#problem-records-snosi-health)).

Sysexts are EROFS `/usr` overlays downloaded by per-component
systemd-sysupdate transfers and merged by systemd-sysext. They do not carry
`/etc` or `/var` payload; tmpfiles copies narrowly captured factory `/etc`
defaults when required. See [sysext design](sysexts.md). Cross-repository
producer/consumer boundaries are mapped in
[integration contracts](../integration-contracts.md).

## Publication and testing

`.github/workflows/build.yml` publishes sysexts. `build-images.yml` builds
four OCI profiles and signs immutable digest references before promoting
`latest`. `forky-publish.yml` publishes signed images of the same products on
Debian testing (forky) as an opt-in preview and moves `:forky` (ADR-0050,
ADR-0051). `build-installer-iso.yml` builds Firn and publishes a signed index
at `isos/native/v1/`. Its public key and publication scripts remain under
`shared/native-ab/keys/` and `shared/native-ab/publish/`; the stable URL is
derived by `workers/native-installer-redirect/`. After the index and the
redirect verify, the promote job prunes installer ISOs outside the keep
window: the live ISO, the two before it and every object younger than 24
hours stay, and one run deletes at most 30 objects (ADR-0036). Every other R2
deletion keeps ADR-0018's exact-object gate, and source cleanup deletes no R2
objects.
`shared/native-ab/ci/` retains the mkosi pin helpers for the ISO.

`validate.yml` runs non-root contracts, guards and configuration checks;
privileged bootc install and secure lifecycle evidence belong to separate
lanes. See [CI/CD](ci-cd.md) and [testing](testing.md). Cross-session
corrections use `.memory/README.md`; repository governance is described in
`docs/README.md` and the policy-as-code tests.
