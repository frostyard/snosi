# System Extensions (Sysexts)

Decision record shaping this document:
[ADR-0004](../adr/0004-sysext-authoring-rules.md) (authoring rules:
`/usr`-only payloads, `/opt` relocation, scoped factory-`/etc` capture,
`Upholds=` activation, `required-paths.txt` manifests).

## Post-merge sysctl policy

`reload-sysext.service` runs after both the initial `systemd-sysctl.service`
and the sysext merge, before `sysinit.target`. It reapplies only reviewed
resource limits: `fs.aio-max-nr`, the three inotify limits, and the two
`kernel.keys` limits. Reading the complete effective configuration with
`--prefix` preserves filename ordering, same-name masks and administrator
overrides; it does not apply a package file in isolation.

This deliberately excludes Incus's
`kernel.apparmor_restrict_unprivileged_unconfined=0`, network tuning and
`vm.max_map_count`. They are not approved by this resource-limit repair.
In particular, do not replace the restricted invocation with an unrestricted
sysctl replay. The contract also handles already-published Incus r5 images,
without requiring an extension update before the base fix.

The separate inotify discovery fix (#1134) places base defaults before
`50-incus.conf`, so merging Incus raises rather than lowers its limits.
Use a later administrator file such as `/etc/sysctl.d/90-local.conf` for
local values. Unmerging an extension does not undo kernel values; reboot
after changing the extension set. Rollback to the earlier base removes the
post-merge replay. Validate fresh and upgraded Snow/Floe boots, both with
and without Incus, and recheck other base consumers separately.

## Overview

Sysexts are overlay images that extend the immutable base OS by adding files under `/usr`. They are distributed as EROFS images and managed by systemd-sysext at runtime and systemd-sysupdate for downloads.

## Feature apps in GNOME search

Snow and Snowfield publish same-ID symlinks for new desktop entries in the
live `/usr` merge. GLib watches `/usr/share/applications` by inode, so an
extension mount can replace that directory without invalidating GNOME's
index. The aliases live in `/run/snow-feature-launchers/applications`,
created by tmpfiles before login and appended to the session's XDG data
search path after the existing paths. Base desktop IDs are recorded at image
build time and aren't aliased.

`snow-feature-launchers.service` scans at startup and waits for mount-change
notifications from `/proc/self/mountinfo`. CLI and service activations that
reach the host `/usr` mount wake the same watcher. An enable or disable
preference alone changes nothing. The watcher removes only symlinks whose
inodes match its private records, and never replaces an existing entry.
`/run` starts clean even when rolling back to an image without the watcher.
A watcher failure is logged and retried independently of boot and activation.

## Constraints

1. **Only `/usr`** — Sysexts can only provide files under `/usr`. They cannot directly modify `/etc` or `/var`.
2. **Config injection** — Configs needed in `/etc` must be:
   - Captured to `/usr/share/factory/etc/` during the sysext build (via mkosi.finalize)
   - Injected at boot via systemd-tmpfiles rules in `/usr/lib/tmpfiles.d/`
   - Capture ONLY the specific paths the tmpfiles rules reference — never all of `/etc`. The buildroot `/etc` is the merged base view, so a full capture leaks `/etc/shadow` and SSH host keys into the published sysext (frostyard/snosi#282)
3. **Overlay composition** — All sysexts overlay the same base `/usr`, so file conflicts between sysexts must be avoided.

## Current Sysexts

| Sysext | KEYPACKAGE | Description |
|--------|------------|-------------|
| **1password** | 1password | 1Password desktop app (pinned .deb via verified_download, relocated from /opt; pinned-GID groups via sysusers.d, group-owner polkit policy) |
| **1password-cli** | 1password-cli | 1Password CLI tool |
| **bitwarden** | bitwarden | Bitwarden desktop app (pinned .deb via verified_download, relocated from /opt) |
| **chatgpt** | chatgpt | ChatGPT desktop application with Codex (from persistent.oaistatic.com apt repo) |
| **claude-desktop** | claude-desktop | Claude desktop application (from downloads.claude.ai apt repo) |
| **code-server** | code-server | code-server (VS Code in the browser) — downloaded via `verified_download()` from coder/code-server GitHub releases |
| **coder** | coder | Coder workspaces server — downloaded via `verified_download()` from coder/coder GitHub releases |
| **debdev** | debootstrap | Debian development tools (debootstrap, distro-info, arch-test, archive keyrings) |
| **dev** | build-essential | Build essentials, cmake, Python3, valgrind, gdb, strace, GTK4/WebKitGTK headers, Xvfb for headless GUI tests |
| **docker** | docker-ce | Docker CE, containerd, buildx, compose |
| **edge** | microsoft-edge-stable | Microsoft Edge browser (pinned .deb via verified_download, relocated from /opt) |
| **gitdesktop** | git-desktop | GitDesktop keyboard-first Git client (pinned upstream .deb via verified_download from theBGuy/GitDesktop GitHub releases; Tauri; native /usr layout) |
| **github-copilot** | github | GitHub Copilot desktop app (official pinned .deb via verified_download; Tauri; native /usr layout); off by default and offered only on `snow` and `snowfield` (`X-Snosi-Products` in its `.feature`) |
| **himmelblau** | himmelblau | Himmelblau Microsoft Entra ID login: PAM/NSS modules, TPM-backed HSM PIN, sshd MFA drop-in, browser SSO broker, o365 launchers (upstream stable Debian 13 apt repo); configured with `snosi-himmelblau-setup` |
| **incus** | incus | Incus container/VM manager (Frostyard rebuild of Zabbly's deb, which bundles its own qemu/OVMF/swtpm/virtiofsd under `/usr/incus`), dnsmasq, virt-viewer. Ships no Debian qemu (r4, #1014) |
| **k3s** | k3s | k3s lightweight Kubernetes node — pinned static binary via `verified_download()` from k3s-io/k3s GitHub releases, dpkg-registered through a build-local stub deb |
| **lemonade** | lemonade-server | Lemonade local LLM server (lemond) — downloaded via `verified_download()` from lemonade-sdk/lemonade GitHub releases; libcpp-httplib0.41 dep from trixie-backports |
| **localsend** | localsend | LocalSend file sharing (pinned upstream .deb via verified_download, relocated from /opt by `shared/packages/localsend/relocate.sh`, which also finds and checks the 1 desktop file, `localsend_app.desktop` up to 1.18.2 and `org.localsend.localsend_app.desktop` from 1.19.0, again in `mkosi.finalize`; built against gui-base) |
| **moonlight** | moonlight-qt | Moonlight game-streaming client (Frostyard APT package from frostyard/omarchy-apps, repacked upstream AppImage; pairs with the sunshine host; built against gui-base) |
| **nix** | nix-setup-systemd | Nix package manager with systemd integration |
| **obsidian** | obsidian | Obsidian desktop app (pinned upstream .deb via verified_download, relocated from /opt; built against gui-base) |
| **openbot** | openbot | OpenBot desktop workspace for AI agents. The build extracts the pinned x86-64 AppImage under `/usr/lib/openbot`. Opt-in on Snow and Snowfield. [PolyForm Noncommercial license](https://github.com/nightly-labs/openbot/blob/v0.81.3/LICENSE). |
| **paseo** | paseo | Paseo coding agent workspace desktop app (pinned .deb via verified_download from getpaseo/paseo GitHub releases, relocated from /opt) |
| **podman** | podman | Podman, distrobox, buildah, crun, slirp4netns |
| **pods** | pods | [Pods](#pods): AirPods battery, listening modes and microphone support for GNOME. Opt-in on Snow and Snowfield (x86-64). |
| **sunshine** | sunshine | Sunshine self-hosted game streaming host (official pinned Trixie .deb via verified_download; trixie builds only) |
| **t3code** | t3code | T3 Code desktop app for coding agents. The sysext installs the pinned upstream amd64 deb under `/usr/lib/t3code` and is opt-in on Snow and Snowfield. |
| **tailscale** | tailscale | Tailscale VPN client |
| **voxtype** | voxtype | Voxtype desktop dictation (Frostyard APT package from frostyard/omarchy-apps; bundles wtype, ydotool and wl-clipboard; built against gui-base) |
| **vscode** | code | Visual Studio Code desktop application (from packages.microsoft.com) |

## Sysext Configuration Pattern

Every sysext mkosi.conf follows the same structure:

```ini
[Config]
Dependencies=base

[Output]
ImageId=<sysext-name>
Output=<sysext-name>
Overlay=yes
ManifestFormat=json
Format=sysext

[Content]
Bootable=no
BaseTrees=%O/base
PostOutputScripts=%D/shared/sysext/postoutput/sysext-postoutput.sh
FinalizeScripts=%D/shared/sysext/finalize/sysext-usr-only.sh,%D/shared/sysext/finalize/sysext-strip-product-mesa.sh,%D/shared/sysext/finalize/sysext-required-paths.sh,%D/shared/sysext/finalize/sysext-strip-icon-cache.sh,%D/shared/sysext/finalize/sysext-no-base-owned.sh,%D/shared/sysext/finalize/sysext-upholds-guard.sh

Packages=<package-list>

[Build]
Environment=KEYPACKAGE=<package-name>
```

Key settings:
- `Dependencies=base` — Requires the base image to be built first
- `Overlay=yes` — This is an overlay on the base image
- `BaseTrees=%O/base` — Uses the base image output as the filesystem base
- `Format=sysext` — Outputs an EROFS sysext image
- `KEYPACKAGE` — The package whose version determines the sysext version


### Dependency update metadata

Use the dependency metadata file that matches how the sysext consumes the
upstream artifact:

| Sysext dependency source | Metadata file | Update workflow |
|--------------------------|---------------|-----------------|
| Direct `.deb`, tarball, raw file, or commit archive downloaded with `verified_download()` | `shared/download/sysext-checksums.json` | `.github/workflows/check-dependencies.yml` `check-sysext-updates` job |
| External APT package installed through `Packages=` | `shared/download/package-versions.json` | `.github/workflows/check-packages.yml` |

Do not put sysext-only direct downloads in `image-checksums.json`; that file is
for OCI profile build inputs and triggers the expensive `build-images.yml`
matrix. When adding a new sysext package from an external APT repo, add the
package to `check-packages.yml` so a version change opens a sysext rebuild PR.
When adding a new sysext direct download, add the checksum entry to
`sysext-checksums.json` and add the upstream version check to the
`check-sysext-updates` job.

### Attested downloads

A first-party release `.deb` that the upstream workflow attests (GitHub
build-provenance attestation) carries an `attestation` object in its
`sysext-checksums.json` entry:

```json
"attestation": {"repository": "example/app", "signer_workflow": ".github/workflows/release.yml"}
```

`shared/download/verify-attestations.sh [KEY...]` downloads each such pin with
`verified_download()` (so the pinned SHA-256 must match first) and runs
`gh attestation verify FILE --repo R --signer-workflow R/W --source-ref
refs/tags/v<version> --deny-self-hosted-runners`. The source ref is always the
tag of the pinned `version`. It reads `${CHECKSUMS_FILE:-<dir>/sysext-checksums.json}`,
uses `${GH:-gh}`, accepts only key names that match `^[A-Za-z0-9][A-Za-z0-9._+-]*$` (an argument that does not match fails before any file path is built; in the no-argument mode jq checks the key names of the JSON file before it builds the list, so a key with a newline cannot split into 2 keys, and an entry with an `attestation` field and a bad key name fails the run), and fails closed: a named key without attestation metadata, a
missing field, a failed download, a SHA-256 mismatch, a failed verify, or no
attested key at all exits non-zero by default. The build jobs pass
`--allow-empty` because none of the current pins needs an attestation. With
this flag, zero attested pins is a no-op; any pin with an `attestation` field
still has to verify. Explicit named pins cannot use this flag. The script
prints key names and outcomes only.

For an attested pin, the check runs at two points ([ADR-0024](../adr/0024-verify-attestations-of-first-party-sysext-debs.md)):

- **Pin time.** `check-dependencies.yml` (`check-sysext-updates`) writes a
  candidate pin to a temporary copy of the JSON, runs the script on it, and
  moves it over the real file only when it passes. On failure nothing is pinned,
  the job logs `::error::` and fails in its last step, after the PR step, so
  the other updates still get their PR. There are no current callers of the
  poller’s attested pin helper. Use the same script by hand after
  `shared/download/update-checksums.sh <key> <url> <version>` on an attested key
  (the update script keeps `.attestation` but does not verify).
- **Every build.** `build.yml` runs the script in the step `Verify attested
  sysext downloads`, just before `Build main and sysexts`, with
  `GH_TOKEN: ${{ github.token }}`. The job keeps `permissions: contents: read`:
  the attestations API of a public repository needs no other scope. The
  pinned SHA-256 binds the bytes that mkosi downloads later to the attested
  digest. The check is a workflow step because `gh` is not in the mkosi
  buildroot.

`test/verify-attestations-test.sh` covers verification and pinning with a stub `gh`.

Every sysext must also have a `mkosi.images/<name>/required-paths.txt`: one
absolute path per line (comments with `#`) that must exist in the finished
buildroot. The shared finalize script
(`shared/sysext/finalize/sysext-required-paths.sh`) fails the build if any is
missing. This guards against publishing structurally broken images: the
2026-07-01 incus sysext (`1+7.2-debian13-202607011055`) shipped without any
`incus-base`/`incus-client` payload (no `incusd`, no CLI, no units) and
nothing in the pipeline noticed. List the KEYPACKAGE's main binaries, the
payload of load-bearing dependency packages, the primary unit files, and the
`multi-user.target.d/10-<name>.conf` activation drop-in. mkosi runs the shared
check in addition to (after) the image's own `mkosi.finalize` — file-detected
default scripts compose with explicit `FinalizeScripts=` entries.

Entries may contain internal spaces. The parser trims only surrounding
whitespace and comments, preserving the path itself for the required-path
check.

Every sysext also runs
`shared/sysext/finalize/sysext-usr-only.sh` against that delta. It rejects any
entry below `/opt` (or `/opt` itself being a file or symlink), naming the first
offending path; the empty `/opt` mountpoint directory is harmless. The guard
uses physical traversal (`find -P`) and never follows a symlink into a host
path.

**Why only `/opt`:** mkosi's sysext output is produced by systemd-repart from
`sysext.repart.d/10-root.conf`, which copies exactly `CopyFiles=/usr/` and
`CopyFiles=/opt/` from the buildroot. Nothing else in the delta ships, so
buildroot `/var` is inert build residue — `/var/log/dpkg.log`, package caches,
and dpkg-trigger state such as `/var/lib/emacsen-common/...` or
`/var/lib/dictionaries-common/...` written by postinsts that run after mkosi's
package-manager cleanup — and inspecting it only produces a per-package
allowlist that grows one CI failure at a time (the first draft of this guard
did exactly that). `/opt` is the one non-`/usr` tree that does ship, and at
runtime it is a bind mount to `/var/opt` that sysext overlays shadow, so a
sysext `/opt` payload is both published and unusable: relocate it to
`/usr/lib/<package>` with `/usr/bin` symlinks (see Package Relocation).
`test/sysext-usr-only-test.sh` pins the `CopyFiles=` set when the `.mkosi`
checkout is present, so a mkosi bump that starts packing more of the buildroot
re-opens the guard's scope explicitly.

**Delta semantics:** for `Overlay=yes` images the finalize `$BUILDROOT` is the
sysext DELTA (the overlay upper layer — exactly what ships), not the merged
base view. Only list paths the sysext itself provides. A package that is also
in the base tree need not contribute any paths to the delta. Do not list
base-owned paths even if they exist at runtime: `wget` in debdev's list
failed CI on the first run.

For some extensions the primary program comes from the install script, not `Packages=`. For example, `code-server`, `coder`, `edge`, `bitwarden`, `gitdesktop`, `github-copilot`, `paseo`, and `sunshine` install pinned upstream debs with `verified_download()` and `dpkg -i`. `github-copilot` uses GitHub's official `.deb` and `gitdesktop` uses the upstream GitDesktop `.deb`; both Tauri payloads already have a native `/usr` layout. The shared postoutput script resolves every `KEYPACKAGE` version from the merged dpkg database. `edge` does the same via the shared `shared/packages/edge/mkosi.postinst.d/edge.chroot` (pinned Edge .deb, postinst repo hooks stripped, `/opt/microsoft/msedge` relocated to `/usr/lib/microsoft-edge`, product logos symlinked into hicolor); its runtime dependency list comes from `Include=%D/shared/packages/edge/mkosi.conf`, used by the Edge sysext. `bitwarden` follows the same shape (`shared/packages/bitwarden/`): pinned .deb, `/opt/Bitwarden` relocated to `/usr/lib/Bitwarden`, SUID `chrome-sandbox`, desktop-file `Exec=` rewrite, deps via `Include=`. `paseo` is the same shape again (`shared/packages/paseo/`), plus the `edge`-style update-alternatives repointing (its deb registers `/usr/bin/Paseo` through `/etc/alternatives`, which a sysext never ships).

## Sysext-Specific Extra Files

Some sysexts include extra files via their own `mkosi.images/<name>/mkosi.extra/`:

### 1password
- Desktop app installed from a pinned `.deb` (`sysext-checksums.json`) via `verified_download()` in `mkosi.images/1password/mkosi.postinst.chroot` — NOT `Packages=1password` from the apt repo, because the deb postinst unconditionally curls its signing key and dpkg maintainer scripts run in the buildroot without DNS; the script strips the `installAutoupdateChannel` call and the helper-binary `chgrp` lines from the postinst (edge-style `dpkg-deb -R`/`-b` repack — the chgrps target dynamic GIDs that get re-pinned anyway and EINVAL in rootless builds) and keeps the rest of the offline `installFiles` half. The deb tracks the same `downloads.1password.com` stable channel as 1password-cli
- The deb installs to `/opt/1Password`, relocated to `/usr/lib/1Password` with `/usr/bin/1password` and `/usr/bin/op-ssh-sign` symlinks and a desktop-file `Exec=` rewrite; the deb postinst also leaves its own absolute `1password-mcp` links (`/usr/bin/1password-mcp`, `/usr/lib/1Password/onepassword-mcp`) naming `/opt/1Password`, so `mkosi.images/1password/opt-links.sh rewrite` re-points every link under `/usr` that names `/opt/1Password`, and `mkosi.finalize` fails the build on a link that still names `/opt/1Password` or does not resolve inside the buildroot (snosi#1279); `Packages=` lists only `gnupg2` and `xdg-utils`. The postinst's `dpkg -i` finds the other `Depends` in `gui-base`
- Ships SUID `chrome-sandbox` (Electron) and hicolor icons → `sysext-strip-icon-cache.sh` required; rootless dev builds drop the SUID bit, publish only from CI
- The deb postinst creates `onepassword`/`onepassword-mcp` groups and setgid's `1Password-BrowserSupport`/`1password-mcp`; the chroot `/etc/group` is stripped from the delta, so the postinst pins the GIDs (1936/1938 — 1937 reserved for onepassword-cli) to match the shipped `mkosi.images/1password/mkosi.extra/usr/lib/sysusers.d/1password.conf`, which recreates the groups at boot via `reload-sysext.service`
- The polkit system-auth policy is regenerated with `unix-group:onepassword` as owner — the deb template fills in build-time human users, of which the chroot has none; users join the `onepassword` group to enable CLI/SSH-agent system-auth integration
- `/etc/1password/custom_allowed_browsers` uses the factory pattern: captured by `mkosi.finalize`, injected at boot by `mkosi.images/1password/mkosi.extra/usr/lib/tmpfiles.d/1password.conf`
- Desktop app with no systemd service: no preset, no `Upholds=` drop-in

### bitwarden
- No `mkosi.extra/` — everything comes from the shared package fragment and postinst script (`shared/packages/bitwarden/`)
- Pins the open-source desktop build. From desktop-v2026.11.0 upstream prefixes every asset with its license: `oss-Bitwarden-<v>-amd64.deb` (open source, unprefixed before) or `bit-` (commercial, `commercial-` before), so `check-dependencies.yml` downloads the `oss-` name; `test/bitwarden-asset-name-test.sh` runs its update step against the recorded 2026.11.0 asset list
- Desktop app with no systemd service: no preset, no `Upholds=` drop-in
- Ships hicolor icons — depends on the no-icon-cache pattern (see Desktop Applications in Sysexts below)

### paseo
- No `mkosi.extra/` — everything comes from the shared package fragment and postinst script (`shared/packages/paseo/`)
- Electron app: `/opt/Paseo` relocated to `/usr/lib/Paseo`, SUID `chrome-sandbox`, desktop-file `Exec=` rewritten off `/opt`
- The deb's postinst registers `/usr/bin/Paseo` via `update-alternatives` (i.e. through `/etc/alternatives`, stripped from a sysext), so the postinst repoints it straight at `/usr/lib/Paseo/Paseo` — same fix as `edge`
- `/usr/bin/paseo` symlinks the bundled CLI wrapper (`resources/bin/paseo`), which resolves symlinks back into the bundle itself
- Its postinst's AppArmor block is a no-op in the buildroot, and would only write to `/etc` (stripped) anyway
- Desktop app with no systemd service: no preset, no `Upholds=` drop-in; ships hicolor icons → `sysext-strip-icon-cache.sh` required

### sunshine
- Trixie builds only: `mkosi.conf.d/trixie.conf` adds it to the root `Dependencies=`, and a forky build has no `sunshine` image. Upstream publishes only `debiantrixie` and Ubuntu debs, and the `debiantrixie` deb depends on `libminiupnpc18`, which forky does not ship ([ADR-0037](../adr/0037-build-forky-as-a-second-suite.md); `test/suite-isolation-test.sh` checks the forky sysext set)
- `mkosi.postinst.chroot` downloads Sunshine's official pinned Trixie `.deb` with `verified_download()` and installs it with `dpkg -i`; its payload already uses the native `/usr` layout, so no relocation is needed
- Release asset naming changed in v2026.906.222525: `sunshine_<VER>-1+debiantrixie_amd64.deb` replaced `sunshine-debian-trixie-amd64.deb` (the old name 404s, which broke `check-dependencies.yml` on 2026-09-08; the workflow's URL template pins the new shape)
- The same release moved the tray from GTK3/appindicator/libnotify to Qt6 (`readelf -d /usr/bin/sunshine`: libQt6Widgets/Gui/Core + libXtst, no GTK, no Qt5). `Packages=` therefore carries libqt6core6t64/gui6/widgets6/svg6 and `qt6-qpa-plugins` + `qt6-wayland` (`gui-base` supplies `libxtst6`) — those two are libqt6gui6 *Recommends*, which mkosi never installs, but QGuiApplication aborts the whole process when no platform plugin loads, so they are hard requirements of the sysext
- Through v2026.906.222525 upstream's CPack Depends (`cmake/packaging/linux.cmake`, Qt5 branch of `TRAY_QT_VERSION`) also listed `libqt5widgets5, libqt5svg5`, which dpkg would enforce (~35 MB of never-loaded Qt5 in the delta); the postinst unpacked the deb with `dpkg-deb -R`, stripped exactly that pair, `chmod 0755`'d the mode-0644 maintainer scripts (which `dpkg -i` tolerates but `dpkg-deb -b` refuses), rebuilt, and failed closed when the pair was absent. v2026.914.233613 fixed the Depends to `libqt6widgets6, libqt6svg6`; the guard fired on the 2026-09-15 checksum-update PR and the workaround was removed. The postinst now runs `assert_deb_dependencies_satisfied` on the pristine deb and installs it as-is, failing closed if any `libqt5` reference reappears in Depends — do not add Qt5 to `Packages=`. `test/sunshine-capabilities-test.sh` fixtures the clean install, the Qt5 tripwire, and the unsatisfied-Depends branch with real `dpkg-deb`/`dpkg-checkbuilddeps`
- Desktop-only self-hosted game streaming host for Moonlight; retain the package's `cap_sys_admin,cap_sys_nice` file capability on `/usr/bin/sunshine`, `uhid` modules-load entry, and udev access rules
- The `uhid` modules-load entry and virtual-input udev rules reach udev only via `snosi-sysext-udev-reload.service` (`ExtraTrees=%D/shared/sysext/tree` + the `Upholds=` drop-in). udev parses its rules before `systemd-sysext.service` merges the overlay, so without that reload they were applied on *no* boot, not merely a delayed one — see [udev Rules and Kernel Modules in Sysexts](#udev-rules-and-kernel-modules-in-sysexts)
- The upstream `app-dev.lizardbyte.app.Sunshine.service` user unit is available for manual user startup only: no user preset and no `Upholds=` drop-in provide automatic activation
- Ships a hicolor icon, so `sysext-strip-icon-cache.sh` is required
- `usr/lib/extension-release.d/extension-release.sunshine` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable sunshine --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=1` republishes it at the same package version; remove it when the package version bumps

### chatgpt
- No `mkosi.extra/` and no postinst — OpenAI's `chatgpt` deb (official apt repo at `persistent.oaistatic.com/codex-app-prod/linux/deb`, registered in `mkosi.sandbox` with the repo's own signing key from the deb's postinst) installs natively under `/usr` (`/usr/lib/chatgpt` + `/usr/bin/chatgpt -> ../lib/chatgpt/codex-launcher` symlink), so no relocation is needed
- Electron app that ships NO SUID `chrome-sandbox` (unlike bitwarden/claude-desktop) — it relies on unprivileged user namespaces, which Debian's kernel permits (no `kernel.apparmor_restrict_unprivileged_userns`); the deb's `/etc/apparmor.d/chatgpt` userns-unconfined conffile is stripped from the sysext (only `/usr` ships) and is not needed on Trixie
- The deb's postinst also embeds/installs its apt-repo signing key at `/usr/share/keyrings/chatgpt-archive-keyring.gpg` — that lone keyring ships in the delta but is inert (the `/etc/apt` sources file it pairs with is stripped; updates come via sysupdate, not apt)
- Icon lives in `/usr/share/pixmaps` (unthemed fallback dir, never cache-masked); `sysext-strip-icon-cache.sh` is still included per the mandatory sysext pattern
- Desktop app with no systemd service: no preset, no `Upholds=` drop-in
- `SYSEXT_REVISION=2` republishes 26.1027.51404 because the `+r1` payload never reached R2 (run 41384581449); remove it when the package version bumps

### claude-desktop
- No `mkosi.extra/` and no postinst — the Anthropic `claude-desktop` deb (apt repo at `downloads.claude.ai/claude-desktop/apt/stable`, registered in `mkosi.sandbox`) installs natively under `/usr` (`/usr/lib/claude-desktop` + `/usr/bin/claude-desktop` symlink), so no relocation is needed
- Ships SUID `chrome-sandbox` (like bitwarden); Electron app, hicolor icons → `sysext-strip-icon-cache.sh` required
- The deb's postinst writes an AppArmor userns profile to `/etc/apparmor.d/` and an apt-repo placeholder to `/etc/apt/` — both are stripped from the sysext (only `/usr` ships) and neither is needed on Debian Trixie (userns restriction is Ubuntu 24.04+; updates come via sysupdate, not apt)
- Desktop app with no systemd service: no preset, no `Upholds=` drop-in

### code-server
- `mkosi.postinst.chroot` — Downloads code-server .deb via `verified_download()`, installs with `dpkg -i`. Upstream package targets `/usr/lib/code-server` with `/usr/bin/code-server` symlink and systemd units under `/usr/lib/systemd/`, so no relocation is required.
- `usr/lib/extension-release.d/extension-release.code-server` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable code-server --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=1` republishes it at the same package version; remove it when the package version bumps

### coder

Sysext provisioning runs sysusers before tmpfiles in `reload-sysext.service`.
The graceful tmpfiles mode can otherwise create state as root when its intended
owner is absent. `test/sysext-account-order-test.py` replays the shipped commands
and checks fresh and previously root-owned Coder homes.

The tmpfiles step of `reload-sysext.service` is failure-tolerant (`ExecStart=-`).
One failing rule in any merged sysext makes `systemd-tmpfiles` exit 73 or 65.
Without the `-`, the oneshot unit stopped there, and the sysctl line and the
`systemctl daemon-reload` did not run (snosi#1167). Now `systemd-tmpfiles` still
logs each failing rule to the journal, and the later lines still run.
`test/reload-sysext-tmpfiles-test.py` replays a failing rule and runs the unit
shape under real systemd, with a negative control without the `-`.

- `mkosi.postinst.chroot` — Downloads the coder .deb (GitHub release, no apt repo) via `verified_download()`, installs with `dpkg -i`. Single static binary + two units, all natively under `/usr`; no relocation
- `mkosi.finalize` — Captures `/etc/coder.d/` to factory defaults. The deb's `coder.env` is a non-empty 291-byte template of empty key assignments, so `coder.service`'s own `ConditionFileNotEmpty=/etc/coder.d/coder.env` passes on a fresh host and never kept the unit inert (snosi#1117). The template's empty `CODER_HTTP_ADDRESS=` is also exported as an empty string that replaces coder's default `127.0.0.1:3000`, so `coder server` exits 1 with only `CODER_ACCESS_URL` set (snosi#1120). The finalize script rewrites that line in the factory copy to `CODER_HTTP_ADDRESS=127.0.0.1:3000` with a comment, then fails the build unless the factory file is inert as shipped and passes the gate with an access URL alone. Hosts that merged r1 or r2 keep their old `/etc/coder.d/coder.env` (`C` never overwrites)
- `usr/lib/systemd/system/coder.service.d/10-snosi-configured.conf` — `ExecCondition=+/usr/lib/coder-sysext/coder-configured` skips `coder.service` (exit 1, no unit failure, so `Restart=on-failure` does not loop) until the env file can start coder. It also sets `StartLimitIntervalSec=60`/`StartLimitBurst=3`: the deb's `RestartSec=5` never puts 3 starts in its 10 s window, so any configuration coder rejects looped every 5 s; in 60 s the 4th start hits the limit and the unit stays failed
- `usr/lib/coder-sysext/coder-configured` — The `ExecCondition=` helper. It parses `/etc/coder.d/coder.env` as text (never sources it), keeps the last assignment of each key, strips whitespace and one matching quote pair, and exits 0 only when `CODER_ACCESS_URL` is non-empty and coder has a bind address, by coder 2.37.4's rules: a non-empty `CODER_ADDRESS`; or `CODER_TLS_ENABLE` true (`CODER_TLS_ADDRESS`, default `127.0.0.1:3443`); or else `CODER_HTTP_ADDRESS`, default `127.0.0.1:3000`. An absent key takes the default; an empty one does not. It also skips an empty `CODER_ADDRESS=`/`CODER_TLS_ADDRESS=` and a non-boolean `CODER_TLS_ENABLE`, which coder rejects. Each skip prints one line that names the key
- `usr/lib/sysusers.d/coder.conf` — Recreates the `coder` system user at boot (the deb preinst's `useradd` lands in the buildroot `/etc/passwd`, stripped from the delta) with membership in `docker` (mirrors preinst) and `incus-admin` (Incus-template provisioning); `m` lines implicitly create those groups when the owning sysext isn't merged
- `usr/lib/tmpfiles.d/coder.conf` — Factory config injection + `/home/coder` creation
- `usr/lib/systemd/system-preset/40-coder.preset` — Enables `coder.service`, explicitly disables `coder-workspace-proxy.service` (separate opt-in role, needs its own env file)
- `usr/lib/systemd/system/multi-user.target.d/10-coder.conf` — `Upholds=coder-sysext-setup.service` drop-in for reliable boot activation. The setup unit (`coder-sysext-setup.service`, preset-enabled) is a `Type=oneshot` + `RemainAfterExit=yes` unit with no Condition that `Wants=coder.service`. Upholding `coder.service` directly was wrong: systemd retries an upheld unit that does not stay active, forever (snosi#1100). That held while the gate was `ConditionFileNotEmpty=` and it still holds with the `ExecCondition=` gate in `coder.service.d/10-snosi-configured.conf`. `sysext-upholds-guard.sh` found it (#1113). `coder.service` keeps `Restart=on-failure` for crash recovery. `SYSEXT_REVISION=3` republished the bind-address gate, factory template and start limit (r2 was the `CODER_ACCESS_URL` gate) at the same coder version; `SYSEXT_REVISION=4` (snosi#1189) adds the extension-release file; remove it when the coder version bumps
- `usr/lib/extension-release.d/extension-release.coder` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable coder --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=4` republishes it at the same package version; remove it when the package version bumps

### debdev / dev
- `mkosi.postinst.chroot` — Repoints `/usr/bin`+`/usr/sbin` symlinks that route through `/etc/alternatives` to their resolved targets. Sysexts cannot ship `/etc`, so alternatives symlinks created while installing these sysexts' packages would dangle at runtime (observed live: `/usr/bin/automake -> /etc/alternatives/automake`, missing).
- dev ships `xvfb` and `xauth`, so headless GTK test suites can run under `xvfb-run` (with `dbus-run-session` from base). `required-paths.txt` asserts `/usr/bin/Xvfb`, `/usr/bin/xvfb-run` and `/usr/bin/xauth`. dev stays base-built, because Floe has no GUI closure: rather than rebasing it onto gui-base, `shared/sysext/finalize/sysext-strip-product-mesa.sh` removes the trixie Mesa runtime from its delta, so the product's own backports Mesa serves while dev is merged, also under `xvfb-run`'s llvmpipe (`SYSEXT_REVISION=5` republished it, #1318; see [Desktop-App Sysexts Build Against gui-base](#desktop-app-sysexts-build-against-gui-base-issue-781)).

### docker
- On forky, base lacks `iptables`, so the delta carries it. The shared dev/debdev `repoint-alternatives.chroot` hook resolves its command symlinks to their `/usr` targets before the build drops `/etc`. Forky `SYSEXT_REVISION=2` republishes the corrected delta; trixie still uses base's `iptables`.
- `usr/lib/systemd/system-preset/20-docker.preset` — Enable docker.socket + containerd (numbered below 30 so it beats the base image's `30-docker.preset` disable; presets are first-match-wins in lexical order)
- `usr/lib/systemd/system/multi-user.target.d/10-docker.conf` — `Upholds=docker.socket containerd.service` drop-in for reliable boot activation (the socket, not docker.service — dockerd runs `-H fd://` and fails without socket-passed FDs)
- `mkosi.finalize` — Captures `/etc/default/docker`, `/etc/docker`, `/etc/containerd` to factory defaults
- `usr/lib/sysusers.d/docker.conf` — Docker user/group definitions
- `usr/lib/tmpfiles.d/docker.conf` — Factory config injection
- `usr/lib/extension-release.d/extension-release.docker` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable docker --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=1` republishes it at the same package version; remove it when the package version bumps

### edge
- No `mkosi.extra/` — everything comes from the shared package fragment and postinst script (`shared/packages/edge/`)
- Desktop app with no systemd service: no preset, no `Upholds=` drop-in
- The postinst repoints the update-alternatives symlinks (`/usr/bin/microsoft-edge`, `x-www-browser`, `gnome-www-browser`) at the real binary: their `/etc/alternatives` targets are stripped from sysexts, so they would dangle on target systems
- Its icons are hicolor symlinks created by the relocation script — visibility depends on the no-icon-cache pattern (see Desktop Applications in Sysexts below), so on images that still ship `icon-theme.cache` the Edge icon renders generic

### gitdesktop
- No `mkosi.extra/`, relocation, runtime service, or `/etc` capture: the pinned upstream `.deb` (package `git-desktop`, no maintainer scripts) installs the Tauri binary directly at `/usr/bin/gitdesktop`
- Its `Depends` match github-copilot's: gui-base already carries webkit2gtk and GTK3, so only the ayatana appindicator stack lands in the delta
- Runtime needs `git` (in base) plus the user's forge CLI (`gh` for GitHub, `glab` for GitLab), which the sysext does not ship: users install those per-user
- The app bundles Tauri's self-updater pointed at upstream's `latest.json`. It cannot replace a read-only sysext `/usr`, so decline its update prompts; new versions arrive through `check-dependencies.yml` and sysupdate
- Ships hicolor icons, so the shared `sysext-strip-icon-cache.sh` finalize step is required

### github-copilot
- No relocation, runtime service, or `/etc` capture: GitHub's official pinned `.deb` installs the Tauri application directly under `/usr`
- The delta adds only the `github-app:` association in `/usr/share/applications/mimeapps.list`. It leaves the base `mimeinfo.cache` and user preferences alone; the association disappears with the delta
- `mimeapps.list` is a shared path, not a drop-in directory. The base and other sysexts must not also ship this path: overlayfs replaces the whole file rather than merging its entries
- `SYSEXT_REVISION=2` republishes the association at the same package version; remove it when the package version bumps
- Ships hicolor icons, so the shared `sysext-strip-icon-cache.sh` finalize step is required

### Pods

On Snow or Snowfield, turn on **Pods** in Features, or run
`sudo updex features enable pods --now`. Sign out and back in once. The
sysext's vendor `gnome-session@gnome.target.wants/` link starts the packaged
`podsd.service` in the normal GNOME desktop session, not at boot and not as
root. The GDM greeter and GNOME Initial Setup use different session targets;
Pods does not start in either, even when GDM assigns them dynamic users.
If your user manager stays alive across logout (for example, due to another
login or lingering), run `systemctl --user daemon-reload` before signing
out so it sees the new link. `pods status` should answer even when no
AirPods or Bluetooth adapter is present. The daemon waits for BlueZ and
can see it arrive later; the session wrapper filters only BlueZ's expected
missing-name diagnostic, not other errors.

After signing back in, turn on **Pods** in GNOME Extensions, or run
`gnome-extensions enable pods@superwhisper.com` as your desktop user. Snow
sets its built-in extensions with a schema default; Pods does not change
that default or replace your `enabled-extensions` list. Its controls appear
when AirPods connect or battery readings arrive. On a machine without
AirPods, use `gnome-extensions info pods@superwhisper.com` to check that the
extension is loaded and active; the healthy, disconnected applet hides
its controls.

To remove Pods while it is merged, run
`sudo updex features disable pods --now --force`, then reboot. Without
`--force`, updex refuses to remove the active sysext and changes nothing.
Rebooting ends any running Pods user service and unloads the extension
from Shell.

updex leaves an `Enabled=false` drop-in in
`/etc/sysupdate.pods.d/pods.feature.d/00-updex.conf`. GNOME can retain
`pods@superwhisper.com` in `enabled-extensions`; without its files this
entry does nothing. The state directory remains at `$XDG_STATE_HOME/pods`
(default `~/.local/state/pods`). It was empty after removal in the Snow VM
without AirPods. Any saved settings or pairing data stay there for the
next time you opt in; updex removes nothing from your home.

**If you already used the upstream installer:** keep only one install.
A user unit in `~/.config/systemd/user/` (or the user's data directory)
takes precedence over the system-supplied user unit. The home GNOME
extension also takes precedence, and `~/.local/bin/pods` and `pods-ctl`
can shadow `/usr/bin` on `PATH`. Before enabling the sysext, remove the
upstream install with its documented uninstall procedure, keeping state
and keys (do not purge). No installer cleanup or migration runs on
login. To confirm which copy is in use, check `command -v pods`,
`systemctl --user show -p FragmentPath podsd.service` and
`gnome-extensions info pods@superwhisper.com`.

**Optional:** case battery and auto connect need BlueZ experimental
advertisement monitoring. To opt in separately, set `Experimental = true`
under `[General]` in `/etc/bluetooth/main.conf` and reboot or restart
Bluetooth (this disconnects Bluetooth devices). The sysext does not
change BlueZ configuration.

The sysext builds against `gui-base` for the desktop's PipeWire and glibc
(v1.0.12 needs glibc ≥ 2.39). It packages only allowlisted files from the
SHA-256-pinned upstream archive. The mkosi build overlay verifies the
archive with minisign and the in-tree upstream key before extraction; the
verifier, key, and upstream scripts are not shipped. Only the packaged
GNOME surface, user daemon, CLI, icons and notices enter the image.

### himmelblau
- Base-built (`Dependencies=base`): floe needs Entra SSH logins as much as snow needs GDM ones, and nothing in the set links a GUI toolkit. Packages come from the upstream **stable** Debian 13 repo; its source and key are scoped to `shared/himmelblau/sandbox/` (`etc/apt/sources.list.d/himmelblau.sources`, key `himmelblau.gpg`) and used only by a second mkosi invocation with `--sandbox-tree=shared/himmelblau/sandbox` ([ADR-0020](../adr/0020-scope-third-party-apt-sources.md)). `check-packages.yml` tracks the `himmelblau` sentinel in `package-versions.json`. The retired 2026-07 sysext built from `nightly/latest` (fable audit M10)
- Package set = what the upstream `curl -fsSL https://himmelblau-idm.org/install | sh` bootstrapper selects on a Debian host with sshd, a desktop and a browser: `himmelblau`, `nss-himmelblau`, `pam-himmelblau`, `himmelblau-sshd-config`, `himmelblau-broker`, `himmelblau-sso`, `himmelblau-sso-policies`, `o365`, plus recommended `krb5-user`. Deliberately excluded: `himmelblau-qr-greeter` (hard `gnome-shell` Depends would drag GNOME into a base-built delta; its postinst also compiles a dconf database under `/etc`) and `himmelblau-apparmor` (`/etc/apparmor.d` only, and Trixie's `apparmor` keeps `unix-chkpwd` in complain mode so there is nothing to relax)
- `usr/lib/himmelblau/himmelblau-sysext-setup` + `himmelblau-sysext-setup.service` — the [Runtime Setup Service Pattern](#runtime-setup-service-pattern). The deb maintainer scripts do ALL of the `/etc` integration on a mutable host and they only ever run in the mkosi build chroot (touching the delta's `/etc`, which never ships), so the script replays them idempotently at boot: appends `himmelblau` to the passwd/group/shadow(/initgroups) nsswitch databases, runs `DEBIAN_FRONTEND=noninteractive pam-auth-update --package --enable himmelblau` only while `pam_himmelblau.so` is absent from `common-auth`, adds `use_authtok` to GDM's `pam_gnome_keyring` auth line (Hello PIN unlocks the login keyring), appends `includedir /etc/krb5.conf.d` to a pre-existing `/etc/krb5.conf`, and reloads an already-running `ssh.service` (runtime merge case). Additions only, no deletions, no `systemctl enable` — the unit is ordered `After=reload-sysext.service` (which re-runs sysusers/tmpfiles for the merged tree) and `Before=himmelblaud.service display-manager.service ssh.service`
- `usr/bin/snosi-himmelblau-setup` — the snosi replacement for the bootstrapper's configuration step (see [docs/himmelblau.md](../himmelblau.md)). Writes a **drop-in** `/etc/himmelblau/himmelblau.conf.d/50-snosi-setup.conf`, never a main file: `himmelblau.conf(5)` parses only the highest-priority main file, so an `/etc/himmelblau/himmelblau.conf` masks the deb's `/usr/lib/himmelblau/himmelblau.conf` and the Debian-required defaults it carries (`local_groups`, `home_attr`/`home_alias`, `use_etc_skel`) — which is why the upstream installer has to re-emit them by hand. Re-runs merge existing keys; `--map LOCAL=UPN` maintains `/etc/himmelblau/user-map` (merged by local name) and sets `user_map_file`. Then it runs the integration script, `systemctl restart`s the daemons and prints `aad-tool status`
- `himmelblaud` 4.0.2 does NOT run unconfigured: it exits 1 with "No provider was configured!" after ~13 s of HSM initialisation when no `domain`/`oidc_issuer_url` is set (the man page's "domain is taken from the first UPN" did not hold at daemon start; a 7-second container probe missed the exit and the first live sideload restart-looped). `usr/lib/systemd/system/himmelblaud.service.d/10-snosi-configured.conf` therefore skips the daemon with `ConditionPathExists=|/etc/himmelblau/himmelblau.conf` / `ConditionPathExistsGlob=|/etc/himmelblau/himmelblau.conf.d/*.conf` until the wizard (or an admin) has written configuration
- Activation: `multi-user.target.d/10-himmelblau.conf` upholds ONLY `himmelblau-sysext-setup.service` (a `RemainAfterExit` oneshot, churn-free), which `Wants=himmelblaud.service`. Upholding a condition-gated unit is wrong: a live probe (throwaway units under `/run/systemd/system`) showed systemd retrying an upheld unit whose condition fails 33 times in 12 s before rate-limiting with "Will retry later", so an unconfigured machine would log that forever. A `Wants=` pull is a single clean skip; the wizard `systemctl restart`s the daemon after writing configuration, and on later boots the condition passes. `himmelblaud.service` itself `Wants=` the HSM PIN init and `Upholds=` the tasks daemon
- The integration script's sshd reload is `systemctl --no-block try-reload-or-restart ssh.service`. It runs inside a unit ordered `Before=ssh.service`, so a blocking reload job is queued behind that unit's own start job, and a oneshot has no start timeout: the first sideload hung the setup unit indefinitely until the reload was killed
- `mkosi.finalize` — fail-closed factory capture of the deb-shipped `/etc` files: `ssh/sshd_config.d/30-himmelblau.conf` (`KbdInteractiveAuthentication yes`; Debian's `sshd_config` `Include`s the drop-in dir first and sshd keeps the first value, so it wins over the stock `no`), and the Chromium/Chrome `native-messaging-hosts/linux_entra_sso.json` + `policies/managed/himmelblau.json` pairs. `usr/lib/tmpfiles.d/himmelblau-sysext.conf` places them with `C` rules plus a static factory `/etc/krb5.conf` (`includedir /etc/krb5.conf.d/`; Trixie's `krb5-user` no longer generates one) and the `/etc/himmelblau/himmelblau.conf.d` directory. `krb5-user` registers `kinit`/`klist`/... through `update-alternatives`, so the same tmpfiles file recreates the `/etc/alternatives/k*` links (the incus xz/lzma precedent) and `required-paths.txt` pins the real `*.mit` binaries — the first local build failed the required-paths guard on `/usr/bin/kinit` for exactly this reason
- `usr/lib/systemd/user/timers.target.wants/himmelblau-compliance-check.timer` — static wants link standing in for the postinst's `systemctl --global enable`, whose `/etc/systemd/user` symlink never leaves the build chroot
- Browser SSO (the user-scope broker) only works silently for a Unix account that authenticated through Entra: the PRT is keyed by Unix account, so a plain local login loops through interactive prompts on every request ("Silent PRT SSO cookie unavailable" / "Broker method failed for uid 1000: Unable to find account"). `--map LOCAL=UPN` plus a fresh login is the fix; `aad-tool cache-clear` is needed after adding a map because the resolver cache keeps the pre-map idmapped uid for `cache_timeout`
- `apply_policy` (written `true` by default, as the upstream installer does) gates Intune enrollment and the compliance check in `src/daemon/src/daemon.rs` (`if !cfg.get_apply_policy() || cfg.get_oidc_issuer_url().is_some()` → "compliance check: unavailable for current configuration"; enrollment via `spawn_intune_policy_application_if_due` runs only inside a PAM auth). Without it a compliant-device conditional-access tenant returns `AADSTS530003` for every PRT exchange
- Live-verified on a snow install 2026-09-09: NSS resolves an Entra UPN with a mapped UID, `pam-auth-update` and the sshd drop-in land, the HSM PIN is TPM-sealed, and `--hsm-type tpm` works — but only if chosen before the daemon's first start; switching later needs the cache db reset described in [docs/himmelblau.md](../himmelblau.md)
- `test/himmelblau-sysext-setup-test.sh` (validate.yml) pins all of the above against a scratch root with PATH stubs, plus tmpfiles-`C` ↔ factory ↔ `required-paths.txt` ↔ `mkosi.finalize` parity
- `usr/lib/extension-release.d/extension-release.himmelblau` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable himmelblau --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=1` republishes it at the same package version; remove it when the package version bumps

### incus
- `mkosi.finalize` — Captures the tmpfiles-referenced `/etc` paths to factory defaults
- `shared/sysext/finalize/sysext-strip-product-mesa.sh` — Removes the trixie Mesa runtime from the delta, so a merged incus cannot shadow-downgrade the Mesa every product pins (from trixie-backports on trixie). `SYSEXT_REVISION=7` republishes it at the same incus version (#1318)
- `usr/lib/systemd/system-preset/40-incus.preset` — Enable incus services
- `usr/lib/systemd/system/multi-user.target.d/10-incus.conf` — `Upholds=` drop-in for reliable boot activation (sockets + startup + sysext-setup; incus.service itself is socket-activated). `incus-lxcfs.service` is deliberately not upheld: it has `ConditionVirtualization=!container`, and systemd retries an upheld unit with a failed condition forever (snosi#1100). `sysext-upholds-guard.sh` found it (#1113); `incus-sysext-setup.service` `Wants=` it instead (a single clean skip inside a container), and `incus-lxcfs.service` keeps `Restart=on-failure` for crash recovery. `SYSEXT_REVISION=5` republishes the fix at the same incus version
- `usr/lib/systemd/system/incus-sysext-setup.service` — Oneshot (`RemainAfterExit=yes`) post-merge setup (subuid/subgid); also the upheld unit that `Wants=incus-lxcfs.service`
- `usr/lib/incus/incus-sysext-setup` — The setup script the service runs
- `usr/lib/sysusers.d/rdma.conf` — User/group definition (base owns the dnsmasq user: base ships the same `dnsmasq.conf` path, so an incus copy never shipped)
- `usr/lib/tmpfiles.d/incus.conf` — Factory config injection + runtime dirs + xz alternatives links
- `required-paths.txt` pins `libepoxy.so.0`, `libopus.so.0`, `libgstreamer-1.0.so.0` and `libgtk-3.so.0` in addition to the incus payload: the deb bundles its own `/usr/incus/bin/qemu-system-x86_64` (incusd's wrapper puts `/usr/incus/bin` first on `PATH`, so it, not Debian's qemu, is what gets probed) and the delta must carry that binary's GTK3/media closure itself — see "A Sysext Delta Is Only Valid Against the Base It Was Built On"
- `usr/lib/extension-release.d/extension-release.incus` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable incus --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=6` republishes it at the same package version; remove it when the package version bumps
- `usr/lib/systemd/system/incus-restart-if-changed.service` + `usr/lib/incus/incus-restart-if-changed` — `EXTENSION_RESTART_UNITS=` in `extension-release.incus` makes `systemd-sysext` run this oneshot after a merge, and after a refresh that changed the set of extensions or was forced with `--always-refresh=yes`, as the last step of a live updex refresh is; not under `--no-reload`. It compares the binary the running incusd was started from (`/proc/<pid>/exe`) with the merged `/usr/incus/bin/incusd` and queues `systemctl try-restart incus.service` only when they differ and `incus.service` is `active`, because an old daemon cannot use the new binary for `incus exec` ([ADR-0047](../adr/0047-restart-incusd-when-a-refresh-changes-it.md)). It never touches `incus.socket` or `incus-startup.service`: that would stop the instances. `journalctl -u incus-restart-if-changed.service` shows each decision. `test/incus-restart-if-changed-test.sh` pins it. `SYSEXT_REVISION=8` republishes it at the same incus version

### k3s
- `mkosi.postinst.chroot` — Downloads the pinned k3s static binary (bare binary on k3s-io/k3s GitHub releases, no deb/apt repo) via `verified_download()`, then builds a minimal stub deb around it (`dpkg-deb -Znone`, version read from the same `sysext-checksums.json` entry) and installs with `dpkg -i` so the shared postoutput script can resolve `KEYPACKAGE=k3s` from the merged dpkg database like every other sysext. The pinned sha256 is upstream's own published `sha256sum-amd64.txt` value, and the URL percent-encodes the `+` in the release tag (`v1.36.2%2Bk3s1`)
- Multicall symlinks `kubectl` and `crictl` -> `k3s` (relative, so they resolve in buildroot and merged root alike). Deliberately NO `ctr` symlink: docker's containerd.io ships a real `/usr/bin/ctr`, and two merged sysexts claiming one path shadow each other — use `k3s ctr`
- `usr/lib/systemd/system/k3s.service` / `k3s-agent.service` — adapted from the upstream installer's generated units (`/usr/bin/k3s`, `Type=notify`, `Delegate=yes`, modprobe br_netfilter/overlay). Declarative role selection: both are preset-enabled, but `k3s.service` has `ConditionPathExists=!/etc/default/k3s-agent` while `k3s-agent.service` has `ConditionFileNotEmpty=/etc/default/k3s-agent` — a fresh node runs a standalone server (matching upstream curl|sh behavior); writing `/etc/default/k3s-agent` (K3S_URL= + K3S_TOKEN=) is the single switch that turns the node into an agent
- Activation: `multi-user.target.d/10-k3s.conf` upholds ONLY `k3s-sysext-setup.service` (a `RemainAfterExit` oneshot with no Condition, churn-free), which `Wants=` both role units. Upholding the two role units directly was wrong: one of them always has an unmet condition and systemd retries an upheld unit with a failed condition forever (snosi#1100: 93,566 journal lines on one host). Same pattern as himmelblau. The role units are no longer upheld, so a role switch on a running node needs: write `/etc/default/k3s-agent`, then `systemctl stop k3s` and `systemctl start k3s-agent` (or reboot). `SYSEXT_REVISION=1` republishes the fix at the same k3s version; remove it when the k3s version bumps
- No `/etc` factory capture or tmpfiles needed: k3s reads `/etc/rancher/k3s/config.yaml` and `/etc/default/k3s{,-agent}` (admin-written, persistent `/etc` overlay) and keeps all state under persistent `/var/lib/rancher`
- Dependency check tracks the upstream *stable* channel (`update.k3s.io/v1-release/channels/stable`), not GitHub "latest" (new minors reach latest before stable)
- `usr/lib/extension-release.d/extension-release.k3s` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable k3s --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=2` republishes it at the same package version; remove it when the package version bumps

### lemonade
- `mkosi.postinst.chroot` — Downloads the lemonade-server .deb (GitHub release, no apt repo) via `verified_download()`, installs with `dpkg -i`. Everything ships natively under `/usr`; no relocation
- `Packages=` carries the deb's runtime `Depends` that `base` lacks, including `libcpp-httplib0.41`. On trixie, the sandbox's low backports pin still selects it as the sole candidate. The postinst's `dpkg -i` finds the other dependencies in `base`
- `mkosi.finalize` — Captures `/etc/default/lemond` to factory defaults; Lemonade 11.8's `lemond.service` reads `EnvironmentFile=-/etc/default/lemond` (HF_TOKEN, LEMONADE_API_KEY — the deb ships only a commented template, no real secrets)
- `usr/lib/sysusers.d/lemonade-groups.conf` — Adds the `lemonade` user (created at boot by the deb's own sysusers fragment) to `systemd-journal` and `render` (GPU access), mirroring the deb postinst's build-time-only `usermod` calls
- `usr/lib/tmpfiles.d/lemonade.conf` — Factory `/etc/default/lemond` injection
- `usr/lib/systemd/system-preset/40-lemonade.preset` — Enables `lemond.service` (web UI on port 13305)
- `usr/lib/systemd/user-preset/40-lemonade.preset` — Disables the legacy per-user `lemond.service` the deb still ships (superseded by the system service)
- `usr/lib/systemd/system/multi-user.target.d/10-lemonade.conf` — `Upholds=lemond.service` drop-in for reliable boot activation
- `usr/lib/extension-release.d/extension-release.lemonade` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable lemonade --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=1` republishes it at the same package version; remove it when the package version bumps

### nix

Nix recreates Debian's `nix-users` client group at boot. Client access is
opt-in: after merging the extension, run `sudo usermod -aG nix-users USER` and
start a new login session. This grants daemon-socket access, not Nix
`trusted-users` privileges. `test/nix-client-group-test.py` checks real socket
access for a group member, denial for a nonmember, and existing-GID preservation.

- `mkosi.finalize` — Captures `/etc/nix` to factory defaults
- `usr/lib/systemd/system/nix.mount` + `nix-daemon.service.d/mount-binding.conf` — `/nix` bind mount wiring
- `usr/lib/systemd/system-preset/40-nix.preset` — Enable nix.mount + nix-daemon + `nix-sysext-setup.service`
- `usr/lib/systemd/system/multi-user.target.d/10-nix.conf` — `Upholds=nix.mount nix-sysext-setup.service` drop-in for reliable boot activation. `nix-sysext-setup.service` is a `Type=oneshot` + `RemainAfterExit=yes` unit with no Condition (`After=nix.mount`, `Before=` the daemon units) that `Wants=nix-daemon.socket nix-daemon.service`. Upholding the daemon units directly was wrong: both carry `ConditionPathIsReadWrite=/nix/var/nix/daemon-socket`, and systemd retries an upheld unit with a failed condition forever (snosi#1100). `sysext-upholds-guard.sh` found it (#1113). `nix-daemon.service` has no `Restart=`; `nix-daemon.socket` re-activates it on the next connection. `SYSEXT_REVISION=3` republishes the fix at the same nix version. `SYSEXT_REVISION=4` (#1111) ships `nix-sysext.conf`; `SYSEXT_REVISION=5` (#1164) moves the daemon-socket and per-user rules to `/var/lib/nix`
- `usr/lib/systemd/system/nix-sysext-setup.service` — The upheld activation oneshot described above
- `usr/lib/sysusers.d/nix.conf` — Nix user/group
- `usr/lib/tmpfiles.d/nix-sysext.conf` — Root:nixbld 1775 store (`/var/lib/nix/store`), the `daemon-socket` (0770 root:nix-users, cleaned at boot) and 1777 `gcroots/per-user` and `profiles/per-user` directories under `/var/lib/nix/var/nix`, and the factory `/etc/nix` copy; base's `nix.conf` keeps the `/var/lib/nix` backing directory
- `usr/lib/extension-release.d/extension-release.nix` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable nix --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=6` republishes it at the same package version; remove it when the package version bumps

The nix system tmpfiles rules (`/usr/lib/tmpfiles.d`) target the bind-mount source `/var/lib/nix`, never `/nix` (snosi#1164). Debian's user-session rules (`/usr/share/user-tmpfiles.d/nix-daemon.conf`) still create per-user paths under `/nix` and need `nix.mount` to be active. `systemd-tmpfiles-setup.service` and `reload-sysext.service` run before `nix.mount`: the sysext supplies the unit, so PID 1 loads it only at the last `daemon-reload` of `reload-sysext.service`. Before the mount, `/nix` is an empty directory on the read-only root, so Debian's `nix-daemon.conf` rules failed with exit 73, `reload-sysext.service` stopped before its `daemon-reload`, and no sysext unit loaded. Since snosi#1167 a failing tmpfiles rule no longer stops the `daemon-reload`: the tmpfiles line has a `-` prefix. On `/var` the rules always work, and the bind mount shows the result at `/nix/var/nix/...`, which `nix-daemon.socket` needs (`ConditionPathIsReadWrite=`). The lab dev run `dev-nix-sysext-boot-hlqfm` (2026-10-27) showed the bug with the published r4 and the fix on two boots. `mkosi.finalize` deletes Debian's `nix-daemon.conf` after it checks that its four rules are unchanged, and fails the build if Debian changes them or if any tmpfiles rule targets `/nix`.

`nixbld` is a group only, never an owner. The sysext file name must not equal a base path: mkosi `Overlay=yes` drops such files from the delta (snosi#1111; `test/sysext-authoring-contract-test.sh` enforces it). `test/nix-state-ownership-test.py` tests the base+sysext composition, retained store outputs and local-config preservation.

### podman
- No `mkosi.extra/` unit files: the Debian packages ship the units (`podman.socket`, `podman.service` and others) in `/usr/lib/systemd/system`, and the build guard checks the delta for them
- `usr/lib/extension-release.d/extension-release.podman` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable podman --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=1` republishes it at the same package version; remove it when the package version bumps

### Retired server add-ons

Snosi no longer builds or offers `lodge`, `porterd`, `maild` or `notesd` on
any product or suite ([ADR-0044](../adr/0044-retire-unused-server-sysexts.md),
[ADR-0053](../adr/0053-stop-distributing-the-notesd-sysext.md)). Frostmarks
has no Snosi build or transfer. This does not remove the Frostmail Flatpak
or change separately installed packages.

Fresh hosts do not show these add-ons in `updex features list`. On upgrade,
Updex enumerates the current feature/transfer definitions, not the enabled
flags or raw files left on disk. A local enablement drop-in alone does not
restore a missing definition. The OS upgrade does not remove any local raw
images, links, data or configuration. It also does not stop a manually
installed service or withdraw a published file.

On a same-suite update, a compatible linked image still merges, and its own
units, presets and sysusers fragments still come from that image. The add-on
is no longer updated. On a suite switch, systemd-sysext does not merge an
incompatible old-suite image; Updex sees no active transfer for the retired
feature to relink. The old link and files stay available for rollback. The
loss of that runtime on a suite switch is not an uninstall. These statements
assume no separately supplied transfer/feature definitions.

To remove an installed server sysext, first back up its application data
and keep a copy of the old signed artifacts. Remove one add-on at a time;
this does not uninstall a separately installed package.

- **While the feature is still defined:** run
  `sudo updex features disable <name> --now --force`, then reboot. Without
  `--force`, Updex refuses to remove an active sysext. Unmerging files and
  reloading systemd do not stop processes already running; the reboot ends
  them.
- **Once the feature is no longer defined:** Updex cannot remove it by name.
  Move only the selected add-on's `/var/lib/extensions/<name>.raw` link out
  of the extensions directory and move its matching `<name>_*.raw` files
  and any `<name>.raw` alias from `/var/lib/extensions.d/` to a backup
  directory outside both trees. Verify the link target and file names first;
  do not touch other extensions or any application state. A rollback boots the
  older deployment's own `/etc`, which can still enable the add-on; after rolling
  back, run `sudo updex features disable <name> --now --force` there.
  Reboot so the old image is no longer merged and its processes stop. Rolling
  back and using Updex is an alternative only if you still have a bootable
  deployment that actually includes that feature and transfer.

### pilothouse (retired)
The pilothouse sysext (frostyard-pilothouse, the web administration console
and its root broker) is retired: frostyard/pilothouse is archived. snosi no
longer builds or publishes it, base no longer ships
`usr/lib/sysupdate.pilothouse.d/`, and `check-dependencies.yml` no longer
tracks frostyard/pilothouse. The images already published under
`ext/pilothouse/` stay; any R2 deletion is gated per object (ADR-0018).

A host that has the feature enabled keeps it until an administrator removes
it. Once the host boots a base image without the pilothouse transfer, updex no
longer knows the feature: `updex-update.timer` does not update it, and
updex cannot disable it by name. The link `/var/lib/extensions/pilothouse.raw`
and the staged images in `/var/lib/extensions.d/` stay, so systemd-sysext
merges the last image at every trixie boot, and its `Upholds=` keeps
`pilothoused.service` and `pilothouse.service` running. After a suite switch
to forky, systemd-sysext refuses that trixie image, and updex cannot relink it.

Removing the extension removes its link and staged images, not application
state. The published v0.10.2 units declare `/var/lib/pilothouse` for the
[broker](https://github.com/frostyard/pilothouse/blob/v0.10.2/packaging/deb/pilothoused.service)
and `/var/lib/pilothouse/web` for the
[web service](https://github.com/frostyard/pilothouse/blob/v0.10.2/packaging/pilothouse.service).
Keep `/var/lib/pilothouse` and everything under it unless you choose to
purge that data separately. Deleting it cannot be undone; back it up first
if you might need it again.

This procedure removes the sysext, not a separately installed package.

1. **Stop the services before removing the extension.** If the extension is
   still merged or either unit is running, temporarily mask both units so
   `Upholds=` cannot start them again. Stop the web service first, then
   stop the broker. Do not proceed if any command fails or either service
   is still running.

   Not tried in a VM:

   ```sh
   sudo systemctl mask --runtime pilothouse.service pilothoused.service &&
     sudo systemctl stop pilothouse.service &&
     sudo systemctl stop pilothoused.service
   ```

2. **Remove only the extension.** If the running base still defines the
   feature, run `sudo updex features disable pilothouse --now --force`
   (not tried in a VM), then reboot. The unmerge on its own does not stop
   running services.

   If [updex refuses the live refresh](https://github.com/frostyard/updex/blob/v2.4.1/updex/features.go#L626-L646)
   because another staged extension needs a newer base, the refusal makes
   no changes. Run `sudo updex features disable pilothouse` without `--now`
   (not tried in a VM), then reboot into a base new enough for that staged
   extension before retrying live removal. Plain disable leaves the link and
   images in place, and the runtime masks expire on reboot. Repeat the stop
   step if Pilothouse is merged again. If the new base no longer defines it,
   use the manual path below instead.

   **If the running base no longer defines the feature**, use the discovery
   command below to identify the link, staged images, and any
   `/var/lib/extensions.d/pilothouse.raw` alias. Move only those entries
   out of the two extension directories to a backup location (keep the two
   directories' entries separate), then reboot to drop the live merge.

Neither path deletes the `pilothouse` system user/group, the copied PAM file
`/etc/pam.d/pilothouse`, or the updex drop-in
`/etc/sysupdate.pilothouse.d/pilothouse.feature.d/00-updex.conf`.

**Check for leftover extension files** before manual removal and again after
removal. Run discovery with administrator rights so a restricted directory
isn't mistaken for an empty one. Not tried in a VM:

```sh
sudo find /var/lib/extensions /var/lib/extensions.d -maxdepth 1 \
  \( -name 'pilothouse.raw' -o -name 'pilothouse_*.raw' \
     -o -name 'pilothouse_*.raw.zst' -o -name 'pilothouse_*.raw.xz' \
     -o -name 'pilothouse_*.raw.gz' \) -print
```

After removal there should be no matches; check any errors rather than
assuming empty output means success. After reboot, `systemd-sysext status`
(not tried in a VM) should not list Pilothouse, and
`systemctl status pilothouse.service pilothoused.service` (not tried in a VM)
should report that the units aren't found. `updex features list` (not tried in
a VM) should show the feature as disabled if still defined, or omit it if not.

### readd (retired)
The readd sysext (frostyard-readd, the frostread feed reader daemon and its
Lodge read app) is retired: the frostread app is retired, and saved articles
stay as notes in frostnotes. snosi no longer builds or publishes it, base no
longer ships `usr/lib/sysupdate.readd.d/`, and `check-dependencies.yml` no
longer tracks frostyard/frostread. The images already published under
`ext/readd/` stay; any R2 deletion is gated per object (ADR-0018).

A host that has the feature enabled keeps it until an administrator removes
it. Once the host boots a base image without the readd transfer, updex no
longer knows the feature: `updex-update.timer` does not update it, and
`updex features disable readd` fails with `feature 'readd' not found`. The
link `/var/lib/extensions/readd.raw` and the staged image in
`/var/lib/extensions.d/` stay, so systemd-sysext merges the last image at
every trixie boot, and its `Upholds=` keeps `frostread.socket` and
`frostread.service` running. After a suite switch to forky, systemd-sysext
refuses that trixie image, and updex cannot relink it.

To remove it:

- Before the update, while base still ships the transfer:
  `sudo updex features disable readd --now --force`, then reboot.
- After the update: `sudo rm -f /var/lib/extensions/readd.raw
  /var/lib/extensions.d/readd.raw /var/lib/extensions.d/readd_*`, then
  reboot.

Neither path deletes `/var/lib/frostread` (the daemon's state), the `frostread`
system user, or the updex drop-in
`/etc/sysupdate.readd.d/readd.feature.d/00-updex.conf`; the drop-in names no
feature that exists and has no effect.


### tailscale
- Like Docker, the forky delta carries `iptables` and uses the shared alternatives hook. Forky `SYSEXT_REVISION=2` republishes it without changing the trixie delta.
- `mkosi.finalize` — Captures `/etc/default/tailscaled` to factory defaults (tailscaled requires the EnvironmentFile)
- `usr/lib/systemd/system-preset/40-tailscale.preset` — Enable tailscaled
- `usr/lib/systemd/system/multi-user.target.d/10-tailscale.conf` — `Upholds=tailscaled.service` drop-in for reliable boot activation
- `usr/lib/tmpfiles.d/tailscale.conf` — Factory config injection
- `usr/lib/extension-release.d/extension-release.tailscale` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable tailscale --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=1` republishes it at the same package version; remove it when the package version bumps

### voxtype
- No postinst — `voxtype` comes from the Frostyard APT repository (built by frostyard/omarchy-apps) and apt resolves its runtime dependencies; the text-output chain (`wtype`, `ydotool`, `wl-clipboard`) is bundled so the sysext is self-contained on every desktop product
- `ydotool` has no Trixie candidate, so apt takes the sandbox's trixie-backports one (same pattern as lemonade's `libcpp-httplib0.41`)
- Its deb ships `80-uinput.rules` and the `ydotool.service` **user** unit. The rule only reaches udev via `snosi-sysext-udev-reload.service` — see [udev Rules and Kernel Modules in Sysexts](#udev-rules-and-kernel-modules-in-sysexts); without it `/dev/uinput` stays `root:root 0600`, `ydotoold` cannot start, and voxtype falls through to its clipboard fallback (transcribes, types nothing)
- `usr/lib/modules-load.d/60-voxtype.conf` — loads `uinput`, whose node otherwise exists only as a kmod static node
- `usr/lib/systemd/system/multi-user.target.d/10-voxtype.conf` — `Upholds=snosi-sysext-udev-reload.service`
- `usr/lib/systemd/user/ydotool.service.d/10-voxtype.conf` — `RestartSec=5s`. The deb's unit is `Restart=always` at the default 100ms, so its five permitted starts burn out in ~0.5s and land permanently in `start-limit-hit`; spreading them over ~20s means a slow boot cannot resurrect that failure mode
- Desktop dictation tool with no *system* service of its own: no system preset, and the user unit is started by the user (or their compositor keybinding), not by a preset
- `usr/lib/extension-release.d/extension-release.voxtype` — `EXTENSION_RELOAD_MANAGER=1`, so `systemd-sysext` reloads PID 1 after a merge and the units start in the same boot, for example after `updex features enable voxtype --now` (snosi#1189; [ADR-0026](../adr/0026-sysexts-with-system-units-reload-the-manager.md)). The build guard `sysext-reload-manager-guard.sh` requires it. `SYSEXT_REVISION=2` republishes it at the same package version; remove it when the package version bumps

### vscode
- No `mkosi.extra/` — the Microsoft `code` deb installs natively under `/usr` (`/usr/share/code` + `/usr/bin/code` symlink), so no relocation is needed
- Reuses `shared/packages/vscode/mkosi.postinst.d/vscode.chroot` to add `inode/directory` to `com.microsoft.VSCode.desktop`'s MimeType
- Desktop app with no systemd service: no preset, no `Upholds=` drop-in; the deliverables are the `.desktop` entry and icon (see Desktop Applications in Sysexts below)

## Version Extraction and Naming

The shared postoutput script (`shared/sysext/postoutput/sysext-postoutput.sh`) handles versioning:

1. Reads `KEYPACKAGE` from environment
2. Queries the manifest JSON for the key package's version
3. Handles Debian epoch notation: `5:1.2.3` → `5+1.2.3`
4. Appends `+r{SYSEXT_REVISION}` when `SYSEXT_REVISION` is set in the image's
   `[Build] Environment` (see below)
5. Maps Debian release to VERSION_ID: forky → 14, trixie → 13, bookworm → 12, bullseye → 11, buster → 10.
   Debian testing ships no `VERSION_ID`; on a forky build
   `shared/suite/forky/version-id.postinst.chroot` writes `VERSION_ID="14"`
   into base, so the filename, the `%w` of each transfer and the sysext's
   `extension-release` agree ([ADR-0037](../adr/0037-build-forky-as-a-second-suite.md))
6. Renames the output image: `{IMAGE_ID}_{KEYVERSION}_{OS_VERSION}_{ARCH}.{ext}`,
   preserving whatever compression suffix mkosi produced (`raw.zst` for every
   tracked sysext, see below; `raw`, `raw.gz`, `raw.xz` are also discovered)
   - Example: `docker_5+29.3.0_13_x86-64.raw.zst`
7. Annotates manifest with `.config.key_package` and `.config.key_version`
8. Creates unversioned symlink for systemd-sysupdate MatchPattern

### Publication per suite

`build.yml` publishes the sysexts of both suites to the same
`ext/<name>/` directories in R2 ([ADR-0037](../adr/0037-build-forky-as-a-second-suite.md)).
The `build` job builds and publishes the trixie (`_13_`) files. The
`build-forky` job runs `mkosi --release forky build` and publishes the forky
(`_14_`) files. Every sysupdate transfer matches `%w` in both Source and
Target, so a host selects only the files of its own suite.

- **Order:** repogen's `publish-to-r2` reads `ext/<name>/SHA256SUMS` and its
  `.gpg`, merges its own files in and uploads the result with a plain sync,
  so 2 writers to one directory at the same time can lose an update or leave
  inconsistent metadata. The merge keys on `name:version:OSVersion:arch`, so
  the `_13_` and `_14_` entries stay side by side. `build-forky` declares
  `needs: build`, so it starts after the trixie publish. The workflow
  concurrency group keeps 2 main runs from overlapping.
- **Failure:** when the `build` job fails or is cancelled, `build-forky` is
  skipped. This includes a run where only the final himmelblau check failed
  after the trixie publish. The forky sysexts then publish with the next main
  run that passes.
- **Pull requests:** `build-forky` does not run. `test-forky` builds, collects
  and checks the names with the same steps, beside the trixie `build` job, so
  a pull request tests what main publishes with
  ([ADR-0066](../adr/0066-build-only-what-a-change-needs-in-ci.md)).
  `forky-mechanics.yml` builds the forky sysexts only nightly and on dispatch.
- **Triggers:** a push or a pull request starts `build.yml` only when it
  changes a file that a sysext build reads. `test/sysext-build-inputs-test.py`
  follows every path named by the root configuration and by the jobs, and
  fails when the `paths` list misses one. A daily run at 03:15 UTC picks up
  new upstream packages.
- **Name check:** before any upload, `shared/suite/forky/check-sysext-names.sh`
  requires exactly 1 versioned `_14_` file in `output/sysexts` for each
  `Format=sysext` image of `mkosi --release forky --json summary`, and no
  other versioned file.
- **Manifests:** the manifest names carry no suite, so the forky manifests go
  to `manifests/forky/` and the trixie manifests stay in `manifests/`.
- **HTML indexes:** repogen writes each `index.html` from the local files
  only, and its metadata sync leaves out every published payload. The forky
  publish sets `html-index: false`, so it keeps the indexes that the trixie
  publish wrote; the browser indexes do not list the `_14_` files, which
  `SHA256SUMS` lists.
- **Known gaps:** `himmelblau` is trixie-only for now: its scoped source
  (ADR-0020) builds in a separate invocation, and `build-forky` has no such
  step. `sunshine` is trixie-only because upstream publishes no forky deb.
  `test/build-workflow-permissions-test.py` holds these rules.
  `mkosi.images/base/mkosi.conf.d/forky.conf` removes the feature definitions
  of both from the forky base, so updex and ChairLift do not offer them there.
  A feature that was on before a switch to forky keeps its setting in `/etc`
  and its trixie image, and works again after a switch back. Drop the
  `RemoveFiles=` entry when a forky build starts.

### Compressed output: every sysext publishes as `.raw.zst`

Every tracked sysext `mkosi.conf` sets `CompressOutput=zstd` and
`CompressLevel=3` in `[Output]`, so mkosi writes `<name>.raw.zst` instead of
a bare erofs `.raw`, and the versioned object that reaches R2 is
`<name>_<version>_<os>_<arch>.raw.zst`. Electron-sized payloads shrink to
roughly a third; the object store bill tracks cumulative never-pruned bytes,
so this is the single largest lever on it.

Facts that shape the wiring, each pinned by
`test/sysext-authoring-contract-test.sh` (validate.yml) unless noted:

- **`CompressOutput=` is per-image, not inherited.** In the pinned mkosi it is
  `SettingScope.local`: never passed from the root `mkosi.conf` to subimages,
  so it must be repeated in each sysext's own `[Output]` (there is no shared
  sysext `mkosi.conf` fragment today). The contract test fails any
  `Overlay=yes` image without `CompressOutput=zstd`. `CompressLevel=` IS
  inherited (`SettingScope.inherit`), which is exactly why it is set per
  sysext too and never in the root config: the root value would also change
  the gzip level of every bootc OCI layer, whose digests the secure-build
  contracts pin.
- **Level 19 only for what is new** ([ADR-0066](../adr/0066-build-only-what-a-change-needs-in-ci.md)).
  Published sysexts have level 19, zstd's highest non-`--ultra` level, the same
  choice Fedora RPM makes for publish-once/download-many artifacts. At that
  level compression was 66 to 81 percent of a build, for files that repogen
  then skipped. So mkosi uses level 3, and directly before the publish step
  `scripts/recompress-new-sysexts.sh` recompresses each file whose identity is
  not in the public `ext/<name>/SHA256SUMS`, with the flags that mkosi uses,
  tests the new archive and compares the content. It reads that list without its
  signature, which is safe because repogen makes the publish decision from the
  signed one: a wrong answer costs only size or time. All lookups share a limit
  of 2 minutes; after it, the remaining sysexts count as new
  (`test/recompress-new-sysexts-test.sh`). A sysext from `just sysexts` stays at
  level 3.
- **Nothing downstream needed a change.** `sysext-postoutput.sh` already
  iterated `raw raw.gz raw.xz raw.zst ...` and keeps the suffix
  (`test/sysext-postoutput-test.sh` "discovers a compressed raw.zst output");
  every `<name>.transfer` already listed `.raw.zst` FIRST in both Source and
  Target `MatchPattern`; repogen's `publish-to-r2` action globs
  `*.raw.zst`, parses name/version/os/arch after stripping the suffix, and
  identifies a sysext by name, version, OS version and architecture
  regardless of suffix (`internal/utils/package_identity.go`), so a version
  already published as `.raw` is never re-uploaded as `.raw.zst` (since
  v0.7.2 repogen skips it by identity; see below).
- **The client decompresses in-process.** `frostyard-updex` (2.0.0 in the
  Frostyard stable suite; ≥ 1.2.3 required) detects the suffix
  (`download/download.go`), streams through `klauspost/compress/zstd`
  (`download/decompress.go`), and, because every Target pattern is a
  compressed variant, strips the suffix from the on-disk name
  (`updex/install.go` `buildTargetFilename`, since #128) so
  `/var/lib/extensions.d/<name>_<v>_<os>_<arch>.raw` holds the erofs bytes
  and `CurrentSymlink=<name>.raw` resolves to a dissectable image. No `zstd`
  binary is exec'd.
- **Base still ships the `zstd` CLI** (`mkosi.images/base/mkosi.conf`
  `Packages=`) so an operator can `unzstd` a published object by hand; the
  contract test fails if it is dropped. The mkosi tools tree also carries
  `zstd` (`mkosi-tools/mkosi.conf`), which is what compresses at build time.

Turning compression on therefore republishes nothing by itself: each sysext
arrives compressed with its next KEYPACKAGE or `SYSEXT_REVISION` bump.
Existing `.raw` objects stay valid; the transfer patterns accept both, and a
mixed `SHA256SUMS` is normal during the transition.

### Publishing only unpublished identities

`build.yml` publishes with repogen `publish-to-r2` v0.7.5. Since v0.7.0
repogen reconciles digests: it fails the whole run when a rebuilt sysext has an
identity (`NAME_VERSION_OSVERSION_ARCH`, compression suffix ignored) that
`ext/<name>/SHA256SUMS` already lists with other bytes or another filename.
`skip-duplicates` skips only exact duplicates, and mkosi output is not
byte-reproducible, while every main run rebuilds every sysext.

So the publish step sets `skip-published-identities: true` (repogen v0.7.2,
repogen ADR-0018). repogen syncs the metadata from the R2 bucket itself (never
from the CDN, which can serve stale metadata), reads the published identities
only from `SHA256SUMS` files whose `SHA256SUMS.gpg` signature verifies, and
skips each built sysext whose identity is listed, whatever its bytes. The read
fails closed: a missing or bad signature, or any unreadable manifest, stops the
run, so nothing publishes on a guess. Every built `*.raw*` file must parse as a
sysext, so a broken artifact cannot pass as "already published". When every
identity is skipped, the action uploads and purges nothing and reports
`published=false`; an empty `packages-dir` (no sysext built at all) is still an
error. The step therefore runs on every non-PR event, without a gate.
`test/build-workflow-permissions-test.py` pins the input, the gate and the
action's `repogen-version`/`repogen-commit` pair, and rejects a return of the
retired snosi pre-filter `drop-published.sh` (v0.7.0 to v0.7.1), which read
`SHA256SUMS` without verifying its signature. Dependabot would move
only the action pin, so `.github/dependabot.yml` ignores `frostyard/repogen`:
bump all 3 values by hand, to one release tag's peeled commit.

Before any upload the action also checks, with one `head-object` request per
skipped identity, that the payload object the signed manifest names is still
in `ext/<name>/`. A missing or unreadable object fails the run, because a
rebuild cannot republish that identity: bump the version or `SYSEXT_REVISION`,
or repair the bucket. Run 41384581449 uploaded `ext/chatgpt/SHA256SUMS` after
the payload upload failed; this check keeps such a state loud.
Since v0.7.1 the action also uploads in order (repogen ADR-0017): payloads
first, then a check that every payload arrived, then metadata such as
`SHA256SUMS`, then directory indexes, each upload phase retried. A failed payload
upload therefore stops the run before any metadata names it.

Since v0.7.4 the action writes each `ext/<name>/SHA256SUMS` and its
`SHA256SUMS.gpg` conditionally, in its own upload phase "Phase 3b (guarded
metadata)" after the other metadata and before the indexes
([repogen ADR-0019](https://github.com/frostyard/repogen/blob/v0.7.4/docs/adr/0019-guard-sysext-manifests-and-opt-in-retention.md)).
The metadata restore records the ETag of each manifest and signature it
downloads; the write uses `--if-match` on that ETag, or `--if-none-match '*'`
for a new extension. It writes 1 extension at a time, each `SHA256SUMS`
before its `SHA256SUMS.gpg`. When another publisher changed an object since
the restore, R2 answers 412 and the run stops: that object keeps the other
publisher's bytes, so none of its entries are lost, and no later manifest and
no index is written. The manifests written before the conflict stay
written, and the payloads of the extensions not yet written are listed
nowhere. A 412 on a `SHA256SUMS.gpg` after its `SHA256SUMS` was written leaves
that pair out of step, which repogen and updex both refuse until a rerun
writes both. Rerun the job. A manifest whose bytes did not change is not
written. This needs AWS CLI v2.22 or newer on the runner; an older CLI fails
the step and writes nothing without its condition. The guard does not
replace serialization: the trixie `build` and forky `build-forky` jobs write
the same `ext/<name>/` manifests, so `build-forky` runs only after `build`
(`needs: build`), the workflow concurrency group keeps 2 main runs apart,
and a 412 means that rule broke. snosi does not set
`sysext-keep-versions`, so its default `0` keeps every published version.

Main push runs of `build.yml` are never cancelled by a newer push (only PR
runs are): a cancel during the upload can leave `SHA256SUMS` and
`SHA256SUMS.gpg` out of step, and repogen (since v0.7.0) then refuses every publish until a
person repairs the bucket. A manual cancel of a main run during the publish
step, or the job's 120-minute `timeout-minutes` expiring there, carries the
same risk.

### SYSEXT_REVISION: republishing content fixes

Publishing (`build.yml` → repogen publish-to-r2 with the identity skip above)
publishes only identities absent from R2, keyed on the versioned filename,
so a sysext whose KEYPACKAGE version has not changed is never re-uploaded — tree fixes (presets, drop-ins, tmpfiles,
factory captures) silently do not reach users until the upstream package
version bumps. Concrete case: the `multi-user.target.d` Upholds drop-ins
(52b2bfb, 2026-07-01) landed after the last incus publish, and the nix sysext
had not republished since 2026-03 because `nix-setup-systemd` never bumps.

To force a republish, set `Environment=SYSEXT_REVISION=N` in the sysext's
`[Build]` section. The postoutput script appends `+rN` to the version, which
systemd-sysupdate and dpkg both order strictly newer than the bare version,
while a later KEYPACKAGE version still dominates. Bump `N` for further fixes
at the same package version; remove the setting once the package version
moves on its own.

### Rolling back a published sysext version

A published version cannot be withdrawn by reverting the pin that introduced
it. The publish step skips each identity the signature-verified `SHA256SUMS`
already lists and uploads nothing when nothing is new, so a revert rebuilds
the older identity, finds it listed, and publishes nothing. The newer version
stays in `ext/<name>/SHA256SUMS` and on every host that staged it, so a revert
changes nothing for users.

2 routes, and neither is a workspace edit:

- **One host, while the previous revision is still staged:**
  `sudo updex features rollback <name>` moves every transfer of the feature to
  an older version that is still staged, at once; the new links take effect at
  the next boot, or through a `systemd-sysext refresh` with `--now`. It records
  the rejected version per transfer in `/var/lib/updex/rollback/<feature>`.
  While that record exists, `updex features update` and `updex-update.timer`
  link no version at or below the rejected one and download nothing for the
  feature, so the host stays on its older link. A feature moves as a whole:
  the hold ends only when every transfer it rejected has a version newer than
  its own rejected one linked, which deletes the record, or with `--clear`. A
  feature with several transfers therefore needs a newer eligible version for
  every rejected transfer before it moves again. The command fails, changing
  nothing, when any transfer has no older version on disk.
- **The channel:** publish a repair as a version strictly above the bad one,
  either a `SYSEXT_REVISION` bump at the same package version or a new package
  version, which needs the owner's approval because it is a published release.
  Nothing retracts the bad version from the signed manifests, so size the
  repair against every host that already staged it.

Any downgrade also gives up the fixes the newer version carried.

## Sysupdate Registration

Each sysext distributed to users needs two files in the base image, in its
own component directory at
`mkosi.images/base/mkosi.extra/usr/lib/sysupdate.<name>.d/`:

> Note: a sysext built and published from a separate repository still needs its
> sysupdate wiring registered in the base image (every sysext distributed via
> repository.frostyard.org does). emdash was registered this way until 2026-07-07,
> when it was retired.

Each sysext gets its own `sysupdate.<name>.d/` directory; do not place sysext
transfer/feature files in the shared `sysupdate.d/` target. The OS transfers
that formerly used that target were removed by
[ADR-0018](../adr/0018-remove-native-ab-and-nbc-lanes.md), but
systemd-sysupdate still version-locks enabled transfers sharing a definitions
directory. Component discovery requires a compatible `frostyard-updex`
release before an image depending on this layout is published.

updex is the only updater for sysexts. It downloads into
`/var/lib/extensions.d/` and owns the `/var/lib/extensions/<name>.raw` links
that systemd-sysext merges. The image finalize
(`shared/outformat/image/finalize/mkosi.finalize.chroot`) masks the upstream
`systemd-sysupdate.timer`, `systemd-sysupdate-reboot.timer` and
`systemd-sysupdate-update.timer` in `/etc`; `test/bootc-secure-static-test.sh`
pins all three. The `-update` timer (new in systemd 262) stages images but
never moves an updex link, so a staged revision stays inactive, also after a
reboot; its vacuum (default `InstancesMax=3`, no `ProtectVersion=`) can
delete the image an updex link points to; and it exits 1 whenever a component
has only disabled features. Manual `systemd-sysupdate` runs stay available.

Snow and Snowfield ship a base-image udev rule that tells UDisks to ignore
loops backed by `.raw` images in this staging directory, including their
partitions. The rule also matches `/lib/extensions.d/`, the spelling seen in
sysfs when the backing path is relative to the `/var` mount. This keeps managed
extensions out of GNOME Files without changing how they are merged.
`test/snow-sysext-udisks-test.sh` checks the rule with `udevadm` and Bubblewrap.

### Automatic sysext updates (updex-update.timer)

`frostyard-updex` 2.1.0 ships `updex-update.timer` and
`updex-update.service` under `/usr/lib/systemd/system/`, not enabled.
`mkosi.images/base/mkosi.extra/usr/lib/systemd/system-preset/05-updex.preset`
enables the timer on every image, and a fresh install runs it from its first
boot. The units stage only: the service runs
`/usr/bin/updex features update --no-refresh`. That run downloads, verifies
and links a revision, and the revision takes effect at the next boot (see
[When a sysext update takes effect](#when-a-sysext-update-takes-effect)). Nothing
reboots the machine. The timer runs every 6 hours
(`OnCalendar=*-*-* 00/6:00:00`) with a 1 hour random delay
(`RandomizedDelaySec=3600s`), catches up after downtime (`Persistent=true`)
and starts a service that runs only on AC power (`ConditionACPower=true`). See
[updex ADR-0016](https://github.com/frostyard/updex/blob/main/docs/adr/0016-automatic-sysext-updates-apply-at-next-boot.md).

On Snow and Snowfield, a [timer-only gate](build-pipeline.md#metered-connections)
defers scheduled runs on metered connections and rechecks at the next
scheduled run. Manual `updex features update` and Snow Manager's feature
update still work while metered. The service's AC-power condition and
`updex-suite-switch.service` do not change.

An existing host gets the timer when `preset-reconcile.service` sees it as a
new unit in `/usr/share/snosi/enablement-manifest.txt`. On the first upgrade
without unit-name history, that means the timer is absent from both the
legacy manifest snapshot and the last removal report. On later upgrades it
must be absent from the history carried forward with the booted deployment's
`/etc`. A known timer is not directly preset again, though another unit's
`Also=` can enable it. Reconciliation
skips the timer if systemd reports it as masked. The service runs after
systemd assembles the boot transaction, so the new enablement takes effect
at the next boot. See [upgrade reconciliation](build-pipeline.md#runtime-update-and-policy)
for the limits of the old state.

`frostyard-updex` 2.3.1 also ships `updex-suite-switch.service`
(`Type=oneshot`, `ExecStart=/usr/bin/updex features update --suite-switch`,
`Before=updex-update.service`, `WantedBy=multi-user.target`) with no preset.
`05-updex.preset` enables it too. After a `bootc switch` between Debian suites
(trixie `VERSION_ID` 13, forky 14), it links the running suite's sysext images
at boot, before `updex-update.service` runs. See
[updex ADR-0021](https://github.com/frostyard/updex/blob/main/docs/adr/0021-link-the-running-suites-images-at-boot-after-a-suite-switch.md).

`shared/outformat/image/finalize/updex-timer.finalize` is the build guard. It
fails the image build when a preset enables `updex-update.timer` and either
unit is missing, or when `/usr/share/snosi/enablement-manifest.txt` lacks the
line `system timers.target.wants/updex-update.timer` (without it no existing
host would get the timer). It also fails the build when a preset enables
`updex-suite-switch.service` and that unit is missing, or when the manifest
lacks the line `system multi-user.target.wants/updex-suite-switch.service`.
`test/updex-timer-guard-test.sh` fixtures the guard and its wiring, and checks
both preset lines; `test/bootc-secure-static-test.sh` pins the timer preset
line and the absence of a mask.

**Opt-out.** `systemctl mask updex-update.timer` is the durable per-host
opt-out: a mask survives image updates, and `preset-reconcile` skips masked
units. `systemctl disable --now updex-update.timer` also lasts once the
deployment has recorded the timer in its enablement history. A disable
before then leaves no record for reconciliation; mask the timer to opt out
before it enters the policy. Rollback uses the older deployment's `/etc` and
does not carry back a newer mask or disable. Use
`updex features disable <name>` to stop the updates of one sysext, and
`updex features rollback <name>` to go back one revision: updex then skips
the rejected version and links the next newer one when it is published.
`systemd-sysupdate-update.timer` stays masked (see above).

**Status.** `updex features check` and `updex features list` show, per
transfer, the merged version (`RUNNING`) and the linked version (`LINKED`,
which the next live refresh or boot merges); `features check` also shows the
newest available version. `LINKED` different from `RUNNING` means an update
waits for a live refresh or a reboot. `updex daemon status` shows
whether the timer is enabled, its next run and the last result;
`journalctl -u updex-update.service` shows the runs. On Snow and Snowfield,
`journalctl -u snosi-update-unmetered@updex-update.service` shows metered
deferrals, which do not run the update service or write an update result.

**A revision that needs a base change.** When a sysext revision depends on a
base change, set `UPDEX_MIN_IMAGE_VERSION=<14-digit IMAGE_VERSION>` in its
`extension-release`, by hand, like `SYSEXT_REVISION`. updex compares it with
the `IMAGE_VERSION` of the image that boots next: the staged deployment when
`bootc status` reports one, else the booted image. When that image is older,
updex keeps the old link and reports `needs image >= <value>`; a host with a
new enough staged image links the revision before it reboots. When the running
image is also new enough, a live refresh can merge the revision at once. When the
running image is older than `<value>`, updex skips the live refresh and warns
`refresh skipped: <component> needs image >= <value> (running image
<running>); it takes effect at the next boot`. For `bootc status` to know
that version on composefs deployments, bootc 1.17.7 prefers the OCI config
label `org.opencontainers.image.version` and falls back to the manifest
annotation; bootc 1.17.3 through 1.17.6 prefer the annotation and fall back
to the config label. Snosi publication still requires both fields to match
`IMAGE_VERSION`.

### When a sysext update takes effect

updex first links a new revision. The revision takes effect when
`systemd-sysext` merges it: at once by a live refresh, or at the next boot.

- **Live refresh.** An interactive `sudo updex features update` (without
  `--no-refresh`) refreshes after it links, and the new files are merged into
  `/usr` at once. With updex 2.1.3 and later
  ([updex ADR-0019](https://github.com/frostyard/updex/blob/main/docs/adr/0019-apply-merged-sysusers-and-tmpfiles-on-a-live-refresh.md)),
  updex runs `systemd-sysext refresh --no-reload`, then
  `systemd-sysusers` and `systemd-tmpfiles --create --graceful`, then a second
  refresh that reloads PID 1 (`EXTENSION_RELOAD_MANAGER=1`). A unit that the
  reload starts, for example through `Upholds=`, finds its accounts and paths,
  as at boot. `updex features enable <name> --now`, `disable --now` and
  `rollback --now` use the same refresh. updex never runs `daemon-reload`
  itself: `systemd-sysext` reloads PID 1 only when a merged extension sets
  `EXTENSION_RELOAD_MANAGER=1`. Every sysext that ships a system unit sets it
  (`sysext-reload-manager-guard.sh` enforces this, snosi#1189), so a first
  enable needs no reboot. Before the rule, only the suite sysexts set it, and
  `enable --now` of incus, coder or nix merged the sysext but started its
  units only after a reboot. Older updex reloaded PID 1 before any
  `systemd-sysusers` run.
- **Disable with `--now`.** `systemd-sysext` reads the key of the
  extensions that are merged when it decides to reload: a merge or a
  refresh reads it after it mounts the new set, and an unmerge reads it
  before it unmounts the old set (systemd v262
  [`src/sysext/sysext.c`](https://github.com/systemd/systemd/blob/v262/src/sysext/sysext.c#L1915-L1950)
  `unmerge()`). `updex features disable <name> --now` runs
  `systemd-sysext unmerge` first, before it removes any file
  ([updex v2.1.3 `updex/features.go` L600-609](https://github.com/frostyard/updex/blob/v2.1.3/updex/features.go#L600-L609),
  [`sysext/runner.go` L156-158](https://github.com/frostyard/updex/blob/v2.1.3/sysext/runner.go#L156-L158)).
  The sysext to remove is still merged then. When it ships a system unit,
  its own key makes the unmerge reload PID 1; a key on any other merged
  sysext does the same. The unmerge unmounts every sysext, also the ones
  that stay. updex then removes the files and runs the refresh above, which
  merges the ones that stay again; its last step reloads PID 1 again only when a sysext that stays
  merged sets the key. After the unmerge reload, PID 1 has no unit file of
  the removed sysext, but the reload stops no unit: a unit of the removed
  sysext that runs stays loaded and keeps running until it stops or the
  host reboots. To end it in the same boot, run `systemctl stop <unit>`
  after the disable (before it, an `Upholds=` drop-in starts the unit
  again), or reboot. A plain `systemd-sysext refresh` by hand that removes
  the last extension also reads the key before it unmerges, and reloads.
- **Running daemons.** The reload loads the new unit files but restarts no
  running unit. A daemon that runs during the refresh keeps its old binary
  until it restarts. Run `systemctl restart <unit>`, or reboot, to run the
  new version. A unit that the reload starts runs the new binary. Incus is
  the exception: the incus sysext restarts `incus.service` when the refresh
  changed incusd
  ([ADR-0047](../adr/0047-restart-incusd-when-a-refresh-changes-it.md)). Do
  not name a daemon in `EXTENSION_RESTART_UNITS=`: systemd-sysext restarts the
  named units on every live updex refresh, also when nothing changed, starts
  them when they are stopped, and waits for them during the boot merge. A
  plain `systemd-sysext refresh` with an unchanged set is skipped and restarts
  nothing, and neither does any refresh with `--no-reload`.
- **Next boot.** `updex features update --no-refresh`, the
  `updex-update.timer` run (it uses `--no-refresh`) and a run that warns
  `refresh skipped: …; it takes effect at the next boot` only link the
  revision. updex skips the refresh when it cannot confirm that the running
  image meets the `UPDEX_MIN_IMAGE_VERSION` of a linked revision. The next boot
  merges the revision, and `reload-sysext.service` runs `systemd-sysusers` and
  `systemd-tmpfiles` before its `daemon-reload`.
- **By hand.** A plain `systemd-sysext refresh` keeps the old order: it
  reloads PID 1 before the accounts exist. Then run `systemd-sysusers` and
  `systemd-tmpfiles --create`, and start the units by hand (core ADR-0058). A
  unit that hit its start limit in a failed refresh needs
  `systemctl reset-failed <unit>` first.

### Transfer file (`<name>.transfer`)

Defines how systemd-sysupdate downloads the sysext:

```ini
[Transfer]
Features=<name>
Verify=true

[Source]
Type=url-file
Path=https://repository.frostyard.org/ext/<name>/
MatchPattern=<name>_@v_%w_%a.raw.zst \
             <name>_@v_%w_%a.raw.xz \
             <name>_@v_%w_%a.raw.gz \
             <name>_@v_%w_%a.raw

[Target]
Type=regular-file
Path=/var/lib/extensions.d/
MatchPattern=<name>_@v_%w_%a.raw.zst \
             <name>_@v_%w_%a.raw.xz \
             <name>_@v_%w_%a.raw.gz \
             <name>_@v_%w_%a.raw
CurrentSymlink=<name>.raw
```

`Verify=true` makes systemd-sysupdate authenticate the component's detached
`SHA256SUMS.gpg` before trusting the hashes in `SHA256SUMS`. Repogen signs each
manifest with the Frostyard repository key. The base image ships that
repository-only key at both systemd vendor-keyring names. The `gpg` package is
a runtime dependency of this verification and
must remain in the base package set. Publish and backfill signatures for every
component before shipping an image that enables verification.

### Feature file (`<name>.feature`)

Provides metadata and defaults:

```ini
[Feature]
Description=<description>
Documentation=<url>
Enabled=false
```

All sysexts default to `Enabled=false` — users opt in via systemd-sysupdate configuration. Externally-built sysexts may be registered here too, so do not infer the root `mkosi.conf` dependency list from the sysupdate directory alone.

## Service Activation Pattern (Upholds=)

**Do not rely on `WantedBy=multi-user.target` + preset alone for sysext-provided services.** This combination breaks at boot because:

1. PID 1 scans unit files before the sysext is merged — `tailscaled.service` doesn't exist yet
2. The `/etc/systemd/system/multi-user.target.wants/` symlink points to a missing file and is silently dropped
3. After `reload-sysext.service` merges the overlay and runs `daemon-reload`, the previously-dropped `Wants=` is not re-triggered

**Required pattern:** Ship a `multi-user.target.d/10-<name>.conf` drop-in **inside the sysext** with:

```ini
[Unit]
Upholds=<name>.service
```

This drop-in is brand-new to systemd after the post-merge `daemon-reload`, so it is processed cleanly when `multi-user.target` activates. `Upholds=` also provides crash-restart behavior — if the service dies, systemd will restart it.

Example path inside the sysext: `usr/lib/systemd/system/multi-user.target.d/10-tailscale.conf`

**Never uphold a unit that has a `Condition*=`.** systemd retries an upheld unit whose condition fails, forever (snosi#1100: k3s logged 93,566 journal lines on one host). Uphold a `Type=oneshot` + `RemainAfterExit=yes` unit that `Wants=` the gated unit instead (`himmelblau-sysext-setup.service`, `k3s-sysext-setup.service`): a `Wants=` pull is a single clean skip.

`check-upholds-guard.sh` enforces this in CI (`validate.yml`). For each `Upholds=` target defined in a payload tree, if the unit or one of its `.d/*.conf` drop-ins has a `Condition*=` line, the target must resolve (last assignment wins; main unit, then drop-ins in name order) to `Type=oneshot` and `RemainAfterExit=yes`. Units shipped only by packages are skipped: this guard covers repo-defined units. Fixture suite: `test/upholds-guard-test.sh`.

**Build-time delta check (#1113).** `shared/sysext/finalize/sysext-upholds-guard.sh`, wired into every sysext's `FinalizeScripts=`, covers the package-shipped units. It reads every `Upholds=` in the delta's `usr/lib/systemd/system/*.target.d/*.conf` and resolves each target in the delta first, then in the base tree (an instance through its template; an alias symlink by its target name, 8 hops at most), with drop-ins from both trees (the delta file wins for the same basename; main unit first, then drop-ins in name order). The same rule applies: a conditioned target must be a `Type=oneshot` + `RemainAfterExit=yes` unit. A target that resolves to no unit file and no drop-in (a typo) fails, and so does one masked with a `/dev/null` symlink. The base tree comes from `$MKOSI_CONFIG` (the first `BaseTrees=` entry, mapped under `$SRCDIR` through the `BuildSources=` entry without a target; fallback `$SRCDIR/output/base`), not from `$BUILDROOT`: mkosi runs FinalizeScripts after it unmounts the base overlay, so `$BUILDROOT` holds only the delta, and mkosi has already removed from the delta every `/usr` file the base also ships. A missing base tree fails the build. The `# upholds-guard-allow:` escape below works the same way. Fixture suite: `test/sysext-upholds-guard-test.sh`.

Escape hatch: put `# upholds-guard-allow: <reason>` on its own line immediately above the `Condition*=` line, only when the condition can never fail on an installed system. A trailing inline comment does not work: systemd has no inline comments and it would corrupt the value.

The preset (`40-<name>.preset`) is still required to set the enabled state; the drop-in handles the activation timing.

**Reload the manager (snosi#1189, ADR-0026).** A sysext whose delta ships any entry under `usr/lib/systemd/system` (a unit, a drop-in directory or a drop-in) must also ship `usr/lib/extension-release.d/extension-release.<ImageId>` with the exact line `EXTENSION_RELOAD_MANAGER=1`. Without it, `systemd-sysext refresh` does not reload PID 1, and PID 1 does not know the new units and drop-ins (including the `Upholds=` drop-in above) until a reboot. updex never runs `daemon-reload` itself (updex ADR-0019). User units (`usr/lib/systemd/user`) do not count. `shared/sysext/finalize/sysext-reload-manager-guard.sh`, wired into every sysext's `FinalizeScripts=`, fails the build when the delta ships a system unit entry and the file or the line is missing (a value of `0` or a commented line fails). Fixture suite and repository check: `test/sysext-reload-manager-guard-test.sh`. Add the file to `required-paths.txt`. Adding the file to an existing sysext needs a `SYSEXT_REVISION` bump, so that the fix republishes.

## udev Rules and Kernel Modules in Sysexts

**A `/usr/lib/udev/rules.d/` entry shipped in a sysext is never applied — not
on the boot that merged the sysext, and not on any boot after it — unless the
sysext also ships the post-merge reload described here.**

**Root cause.** `systemd-sysext.service` declares only `Before=sysinit.target`
and carries *no* ordering against `systemd-udevd.service`. udev wins that race
in practice: on a live snow install, `systemd-udevd.service` started at
**8.36s** and `systemd-sysext.service` began merging at **9.24s**. udev parses
its rules directories once, at daemon start, so every rule inside the overlay
is invisible, and nothing later tells udev to look again. This is not
first-boot-only — it repeats identically on every subsequent boot.

`OPTIONS+="static_node="` does **not** rescue this. udev applies static-node
permissions only at daemon startup, which is precisely the moment the rule does
not yet exist.

**How it presented (voxtype, 2026-08-28).** The voxtype sysext ships ydotool's
`80-uinput.rules` (`KERNEL=="uinput", GROUP="input", MODE="0660"`). `uinput` is
not a loaded module, so `/dev/uinput` existed only as a kmod static node at
`root:root 0600`. The rule never applied, `ydotoold` exited with `failed to open
uinput device: Permission denied` and burned its five `Restart=always` attempts
in ~0.5s into `start-limit-hit`, and voxtype silently took its
`fallback_to_clipboard` path. The user-visible symptom was "it transcribes but
doesn't insert text anywhere" — no error surfaced anywhere a user would look.
The sunshine sysext (`60-sunshine.rules` + a `uhid` modules-load entry) had the
same latent defect.

**Required pattern.** The sysext wires the shared payload in `shared/sysext/tree`:

```ini
[Content]
ExtraTrees=%D/shared/sysext/tree
```

and ships the standard activation drop-in at
`mkosi.extra/usr/lib/systemd/system/multi-user.target.d/10-<name>.conf`:

```ini
[Unit]
Upholds=snosi-sysext-udev-reload.service
```

`snosi-sysext-udev-reload.service` runs `After=reload-sysext.service
systemd-udevd.service` and `Before=multi-user.target` — comfortably ahead of any
user session — and executes `/usr/lib/snosi/sysext-udev-reload`, which does, in
this order:

1. `udevadm control --reload` — udev re-reads the now-merged rules directories.
2. `udevadm settle` — `--reload` is asynchronous and applies to *new* devices
   only, so flush the queue before creating any.
3. `/usr/lib/systemd/systemd-modules-load` — load the modules that sysext
   `/usr/lib/modules-load.d/` entries ask for. **Creating the device here is
   what makes the reloaded rule fire**; this step must come after step 1.
4. `udevadm trigger --action=add --subsystem-match=misc` — step 3 emits no event
   for a module that was already loaded, so re-apply rules to `misc` (where
   `uinput` and `uhid` live) to cover a device that existed before the merge.

A module the rule depends on therefore needs its own
`mkosi.extra/usr/lib/modules-load.d/60-<name>.conf` (voxtype ships one for
`uinput`; sunshine's `uhid` entry comes from the deb).

**Scope and limits.** Step 4 is deliberately restricted to the `misc`
subsystem: re-triggering `add` across `input` would churn every keyboard and
mouse through libinput/mutter for no benefit to any sysext shipped here. A
future sysext whose rules match a *different* subsystem's pre-existing devices
will need that subsystem added, with the same explicit justification. Steps 1
and 3 are fail-closed (a failed reload aborts before any device is created
under the stale ruleset; a module that will not load fails the unit) — a silent
success is the exact failure mode this pattern exists to end. `udevadm settle`
timeouts are advisory and only warn.

**Enforced by** `test/sysext-udev-reload-test.sh` (wired into `validate.yml`).
It fixtures the script's command order and fail-closed behavior, pins the
unit's ordering and its lack of an `[Install]` section, and enforces static
wiring parity: the consumer set is *derived* — any sysext whose
`required-paths.txt` claims a path under `/usr/lib/udev/rules.d/` or
`/usr/lib/modules-load.d/` must carry the `ExtraTrees=` line, the `Upholds=`
drop-in, and both shared payload paths, and a sysext that wires the tree
without needing it fails too. That derivation is necessary but not sufficient:
a sysext can ship deb-provided udev rules without naming one in
`required-paths.txt`, so list the rule when you add it.

**Anything added to `shared/sysext/tree` must be inert for every sysext that
includes it** — `ExtraTrees=` takes the whole tree, so a consumer opting in for
the udev reload also receives whatever else lands there.

## Runtime Setup Service Pattern

Some sysexts need to modify files that already exist in the base image (e.g., `/etc/nsswitch.conf`, PAM configs). The tmpfiles `C` (copy-if-absent) directive cannot overwrite existing files, so a runtime setup service is needed instead.

**Pattern** (used by incus and himmelblau):
1. Create an idempotent setup script at `usr/lib/<name>/<name>-sysext-setup` that patches the target files (e.g., adds NSS modules to nsswitch.conf, configures PAM stacks)
2. Create a oneshot systemd service (`<name>-sysext-setup.service`) that runs the script at boot
3. Enable via preset (`40-<name>.preset`)

The setup script must be idempotent — safe to run on every boot without accumulating duplicate entries.

## Desktop Applications in Sysexts

Sysexts can ship GUI applications (`.desktop` entry + icon), but icon visibility
has a trap that made every sysext app show GNOME's generic gear icon until
2026-07-07 (root-caused on the emdash sysext).

**Root cause — the hicolor icon cache is a validity-gated singleton.** GTK 3/4,
GNOME Shell (St's icon theme is a fork of GTK's), and Qt all read
`/usr/share/icons/hicolor/icon-theme.cache` and treat it as an *authoritative
index of the entire theme directory* whenever the cache file's mtime is >= the
theme directory's mtime. The base image ships a cache generated by the
`gtk-update-icon-cache` dpkg trigger at image build time. A merged sysext adds
icon files with their upstream timestamps — typically *older* than the image
build — so the merged `hicolor/` directory mtime (overlayfs surfaces the
topmost layer's dir mtime) stays older than the cache. The cache remains
"valid", the toolkit never readdirs the theme, and every icon not present at
image build time is invisible. Verified by differential test: an identical
copy of the merged tree fails `has_icon('emdash')` with the cache present and
succeeds the moment the cache is stale or absent.

**The pattern (both halves mandatory):**

1. **Images ship NO hicolor cache.** The shared image finalize
   (`shared/outformat/image/finalize/mkosi.finalize.chroot`) deletes
   `/usr/share/icons/hicolor/icon-theme.cache`. With no cache, toolkits scan
   the theme directories and find base *and* sysext icons. Only hicolor is
   stripped — named themes (Adwaita, …) never gain icons at runtime, so their
   caches stay valid and keep their startup benefit.
2. **Sysexts ship NO hicolor cache either.** Every sysext lists
   `shared/sysext/finalize/sysext-strip-icon-cache.sh` in `FinalizeScripts=`.
   If a sysext package pulls in icons, the dpkg trigger regenerates the cache
   inside the merged buildroot and the file lands in the sysext DELTA — a
   snapshot of base + this sysext's icons at build time. Merged on a host, that
   copy shadows the theme's cache for the whole `/usr` overlay and masks other
   sysexts' icons and any base icons newer than this sysext's build. This
   applies equally to sysexts built in other repositories: never
   ship `usr/share/icons/**/icon-theme.cache` in a sysext.

`/usr/lib/<triplet>/gdk-pixbuf-2.0/<abi>/loaders.cache` is another singleton,
but it cannot always be stripped: a base-built extension can introduce
GdkPixbuf on floe, whose base has no graphical stack or fallback loader cache.
Any sysext that ships `loaders.cache` must therefore also ship
`libpixbufloader_svg.so` and register its installed path in that cache. The
shared cache finalizer fails the build otherwise. This is the minimum cache
baseline needed when the same extension is merged on Snow: an incomplete
extension cache shadows Snow's complete cache for all of `/usr`. This happened
live on 2026-09-01 after the rebuilt `dev` and `incus` extensions and Paseo
0.7.0 each published a 2,582-byte cache without SVG. GNOME Shell logged
`Could not load a pixbuf from icon theme` and most of its Adwaita SVG icons
rendered blank even though Snow itself shipped `librsvg2-common` and a correct
cache. Base-built graphical extensions must list `librsvg2-common` explicitly;
it is only a Recommends of GTK/Adwaita and mkosi builds recommends-off.

**Icon placement notes:**

- `/usr/share/icons/hicolor/<size>/apps/<icon>.png` (or `scalable/apps/*.svg`)
  is the spec-correct location and works under this pattern.
- `/usr/share/pixmaps/` (VS Code puts `vscode.png` there) is the unthemed
  fallback path — always scanned, never covered by any cache, so it works even
  on images that predate the fix. Not a reason to prefer it: single size, last
  in lookup order.
- **gsettings/gschema overrides cannot ride sysexts**: defaults only take effect
  via recompiled `gschemas.compiled`, which is a shadow-the-singleton cache
  (same failure shape as the icon cache). Snow ships its system overrides
  for dock favorites and Logo Menu commands in the image tree, not the sysext
  (`zz0-01-snowlinux-desktop` / `zz0-02-snowlinux-apps`). GNOME skips missing
  favorites, and Logo Menu hides optional command entries when the executable
  is missing.
- A running GNOME Shell may not notice icons from a sysext merged mid-session
  (theme rescan is gated on directory mtimes); icons are reliably present from
  the next session start. The `.desktop` entry itself appears without a cache
  concern — GIO scans `/usr/share/applications` directly.
- `/usr/share/glib-2.0/schemas/gschemas.compiled` has the same
  shadow-the-singleton shape and IS stripped by `sysext-strip-icon-cache.sh`
  (since 2026-08-26). Building against `gui-base` (which ships
  `libglib2.0-bin`) means any app deb that drops schema XML fires the
  `libglib2.0-0t64` trigger and compiles a cache from *gui-base's* schema set
  into the delta; merged on snow it masked `org.gnome.SessionManager`,
  `org.gnome.shell`, `org.gnome.mutter` and the `zz0-*` overrides, and GDM
  crash-looped to a bare cursor (claude-desktop 1.37937.1 + chatgpt
  26.820.60940, the first builds after #784). The base image always ships a
  complete cache from its own finalize, so the delta copy is pure hazard.
- `/usr/share/applications/mimeinfo.cache` is the remaining cache with this
  shape. It is NOT stripped today — no current sysext ships one, and absence
  in the base would cost GIO its MIME→app lookups — but a sysext shipping its
  own copy will mask newer base state the same way. Evaluate per sysext.

## Desktop-App Sysexts Build Against gui-base (issue #781)

App sysexts are `Overlay=yes` deltas: an installed *build base* package is
omitted from the delta only when the sysext does not list it in `Packages=`
(mkosi 00c7f0bc8). Built against the server-ish `base`,
an Electron/GTK app's delta carried its whole GUI closure — including
libraries desktop products pin from **other suites** — every product pins
its Mesa runtime through its kernel fragment (from trixie-backports on
trixie; issue #1318), and a
since-retired Hyprland product pinned libxkbcommon/pipewire/alsa/mesa
there too. The merged delta's trixie copy shadow-**downgrades** the
product's version for the entire `/usr` overlay (root-caused live
2026-08-25: chatgpt + claude-desktop deltas shipped libxkbcommon 1.7 over
that product's 1.13 and killed its compositor at the next greeter start
with a missing `V_1.11.0` symbol; snow suffered the same shadowing on mesa
but survived because gbm's ABI tolerated it).

**The fix — `mkosi.images/gui-base`**: an internal, never-published
directory image (base + the common GUI lib closure). Desktop-app sysexts
(1password, bitwarden, chatgpt, claude-desktop, edge,
gitdesktop, github-copilot, localsend, moonlight, obsidian, sunshine, voxtype,
vscode) set
`Dependencies=gui-base` +
`BaseTrees=%O/gui-base`, so their deltas omit the entire common GUI stack
and each product supplies its own suite's version at merge time.

**The contract** (stated in gui-base's own conf): every package in
gui-base must be in the installed closure of EVERY desktop product.
For packages that the sysext does not list in `Packages=`, presence in
`gui-base` drives delta omission. Their versions are irrelevant, so gui-base
installs plain trixie even where products use backports. A package some desktop product lacks must stay OUT (it would
strip that lib from deltas and break the app on that product): today
libxss1 and xdg-utils (absent from snow), zenity / fonts-liberation /
the ayatana-appindicator+dbusmenu stack and gnupg2 / libminiupnpc18
(absent from a since-retired desktop product whose closure the 2026-08-26
verification covered) stay in the deltas that need them, which is safe — a lib no product ships from a divergent suite
cannot shadow-downgrade anything. The closure can also be GROWN to admit
a package: chatgpt's deb hard-depends on mesa-vulkan-drivers (the
divergent mesa family's Vulkan ICDs), which snow never pulled — so
`shared/packages/snow/mkosi.conf` now ships it explicitly (kept in sync
with gui-base by comments on both sides). Verification procedure for additions
(run 2026-08-26): a product's closure = `output/base.manifest` ∪ that
profile's manifest; snow closure = base ∪ `apt-get install --simulate` of
`shared/packages/snow/mkosi.conf` in a podman trixie container using the
repo's `mkosi.sandbox/etc/apt` config and base's dpkg status.
`test/sundog-profile-test.sh` additionally pins gui-base inclusion for
sundog: every package in `mkosi.images/gui-base/mkosi.conf` must appear
explicitly in `shared/packages/sundog/mkosi.conf` (one-way inclusion —
sundog may carry additional product packages).

**The tripwire**: every gui-base sysext also lists
`shared/sysext/finalize/sysext-no-divergent-libs.sh` in
`FinalizeScripts=`, which fails the build if the delta contains any file
matching `shared/sysext/divergent-lib-families.txt` (xkbcommon, pipewire,
mesa, alsa, hyprland, systemd families). This catches the two rot modes:
gui-base losing a package, and apt *upgrading* a lib into the delta
because the app now requires a newer version than gui-base carries.
`test/sysext-divergent-libs-test.sh` (wired into `validate.yml`) pins the
script's behavior plus the wiring parity: BaseTrees=gui-base ⇔ tripwire
present, in both directions.

**Base-built sysexts strip the product Mesa (#1318)**: a sysext that stays
on `base` (every server/CLI sysext, and dev — Floe has no GUI closure) still
installs the trixie Mesa runtime into its delta when a package needs it,
because `base` lacks Mesa, while every product pins its own Mesa runtime
(from trixie-backports on trixie, from forky itself on forky). The gui-base
tripwire covers the app sysexts only, so base-built sysexts run
`shared/sysext/finalize/sysext-strip-product-mesa.sh` instead: it removes
the Mesa runtime files listed in `shared/sysext/product-mesa-paths.txt`
(libgallium, libgbm, libEGL_mesa, libGLX_mesa/_indirect, the DRI drivers,
the drirc defaults, the egl_vendor entry and the Mesa Vulkan ICDs and
layers) from the delta of every sysext whose `BaseTrees=%O/base`, and keeps
the consumers (libglvnd, `libvulkan.so.1`, libdrm, libllvm, the headers and
the unsuffixed `libgbm.so`). mkosi runs `FinalizeScripts` after it unmounts
the base overlay, so `$BUILDROOT` is the delta only and a removal there
cannot create a whiteout or hide a product file — it just leaves the delta
without the path, so the product's Mesa serves. A gui-base-built sysext
must NOT run it, or the tripwire could stop seeing Mesa.
`test/sysext-strip-product-mesa-test.sh` (wired into `validate.yml`) pins
the script's behavior, the wiring, and the premise that makes the strip
safe: every product's kernel fragment pins libegl-mesa0, libgbm1,
libgl1-mesa-dri, libglx-mesa0 and mesa-libgallium for both trixie and
forky. A product that stopped pinning its Mesa would lose GL when a
base-built sysext merges, and that test fails first.

**Deliberately still base-built**: server/CLI sysexts, including incus —
it carries qemu's GUI libs precisely because floe (no GUI closure) needs
them in the delta. Consequence: enabling lib-heavy *server* sysexts on a
desktop product remains cautioned, and sysexts built in
**other repositories** are outside this guarantee entirely — an updex-side
merge-time shadow check is the possible future defense for those
(issue #781's option 4).

**Publishing note**: rebasing a sysext onto gui-base changes content
without changing its KEYPACKAGE version, so each moved sysext carries a
`SYSEXT_REVISION` bump — without it the republish is silently skipped
(`skip-duplicates`) and installs keep the shadowing deltas forever.

## A Sysext Delta Is Only Valid Against the Base It Was Built On

An `Overlay=yes` sysext ships a delta against its base tree. It uses
installed base packages without copying them, provided they are not listed
in the sysext's `Packages=`. That makes the published `.raw` a **frozen
assertion about the base's transitive closure at build time** — and nothing
re-validates it when the base later changes.

This bit incus on Cayo (root-caused 2026-09-01). Until
33455fc (2026-08-25, #771) the base image transitively pulled an entire
desktop, because `network-manager-applet` depends on the
`policykit-1-gnome | polkit-1-auth-agent` virtual and apt satisfied it with
an arbitrary desktop provider. So base carried GTK3, `libepoxy0`,
`libgstreamer1.0-0`, `libopus0`, pango, cairo and gdk-pixbuf. The incus
sysext built 2026-08-04 against that fat base therefore shipped
`qemu-system-gui`, `libsdl2-2.0-0`, `libvte-2.91-0`, `libgtk-vnc-2.0-0`,
`libspice-client-gtk-3.0-5` and `virt-viewer` **without a single one of
their GTK3/media dependencies** — all correctly omitted as "already in the
base".

#771 removed `network-manager-applet`. Cayo images built after it have none
of those libs, and the incus sysext was never rebuilt (its KEYPACKAGE
version had not moved, so `skip-duplicates` skipped every republish). The
merged result on Cayo had 24 unresolved sonames. The user-visible symptom
was total loss of VM support:

```
Error: Failed instance creation: Failed creating instance record:
Instance type "virtual-machine" is not supported on this server:
Failed getting QEMU version
```

The chain: the incus deb bundles its own `/usr/incus/bin/qemu-system-x86_64`
and `/usr/incus/lib/systemd/incusd` prepends `/usr/incus/bin` to `PATH`, so
that binary — not Debian's `/usr/bin/qemu-system-x86_64`, which was present
and working — is what incusd probes. It has `libepoxy.so.0` in its
`DT_NEEDED`, failed with `error while loading shared libraries`, and incusd
silently registered only the `lxc` driver (`incus info` showed
`driver: lxc`, never `lxc | qemu`). `virt-viewer`, `remote-viewer` and
qemu's `ui-gtk.so` were broken the same way. **Snow was unaffected** —
GNOME supplies the identical libs — which is exactly why this reached a
server product undetected.

Rules that follow:

- **A base package removal invalidates every sysext published before it.**
  Deltas do not self-heal; `skip-duplicates` means an unchanged KEYPACKAGE
  version never republishes. Bump `SYSEXT_REVISION` on the affected sysexts
  in the same change that shrinks the base. A revision that needs the new
  base must also set `UPDEX_MIN_IMAGE_VERSION` in its `extension-release`;
  see "Automatic sysext updates (updex-update.timer)".
- **Pin load-bearing library paths in `required-paths.txt`.** The check runs
  against the delta, so listing `/usr/lib/x86_64-linux-gnu/libepoxy.so.0`
  asserts "the delta ships it" — precisely the invariant that broke. Do not
  list the package in `Packages=` while the base still ships it: mkosi
  would reinstall it and the base-tree copy guard would reject the delta.
  incus pins `libepoxy.so.0`, `libopus.so.0`, `libgstreamer-1.0.so.0` and
  `libgtk-3.so.0` for this reason.
- **Diagnose with `ldd`, not with the package list.** On a merged system,
  `for f in /usr/bin/* /usr/sbin/* /usr/libexec/*; do ldd "$f" 2>/dev/null |
  grep -q 'not found' && echo "$f"; done` finds this class in seconds; the
  bundled `/usr/incus/bin` payload needs
  `LD_LIBRARY_PATH=/usr/incus/lib/` to be checked correctly.

**Determining the blast radius of a base removal.** Two facts bound it: which
sysexts were published *before* the base change, and which of them actually
used anything the base stopped supplying.

1. Newest published build per sysext — `curl
   https://repository.frostyard.org/ext/<name>/SHA256SUMS` lists every
   published file (not newest-first; take the max `Last-Modified`).
2. What the old base supplied — for one sysext that was published before the
   change and rebuilt after it, `comm -23` its new manifest package set against
   the old published `.raw`'s (`systemd-dissect --list ... |` the
   `usr/share/doc/<pkg>/` entries). The difference is exactly the set the old
   base had been providing.
3. Intersect that set with every other pre-change sysext's *current* manifest.
   A non-empty intersection means its published delta is missing those packages.

For #771 this gave: incus (88 packages: the whole GTK3/mesa/pulse/gstreamer
closure) and dev (81 of the same). `debdev`, `podman`, `nix`, `1password-cli`
and `tailscale` also predated the change but intersected empty — they link nothing the accidental desktop had supplied. `paseo` looked
suspect but had already been republished at 0.7.0 after the base change, so it
self-healed through an ordinary version bump.

## The VM Runtime Belongs to the Base Image (#1011)

`mkosi.images/base/mkosi.conf` ships `qemu-system-x86`, `qemu-utils` and
`ovmf` next to `virtiofsd`, so every product (floe, snow, snowfield, sundog)
has a working `systemd-vmspawn` (from `systemd-container`, also in every
product) with no sysext merged. nsl and mkosi's VM mode depend on it. `ovmf`
supplies the `/usr/share/qemu/firmware/*.json` descriptors vmspawn selects
firmware from; with none present,
`systemd-vmspawn --firmware=describe --secure-boot=no` fails with "Failed to
find OVMF config". `qemu-utils` and `ovmf` are only Recommends of
`qemu-system-x86`, and mkosi never installs Recommends, so both are listed.

**Why base, not the product package sets:** base is also the build base of
every sysext (and of gui-base). A sysext that pulls Debian qemu packages has
them omitted from its delta, so it cannot shadow the image's copy. A delta
qemu over the image's would be a real failure: after the image moves to a
newer qemu point release, the stale sysext binary sits over the image's newer
`qemu-system-common`/`qemu-system-data`, and qemu refuses to load modules from
a different build. Base placement also keeps one definition instead of copies
per product.

**Incus ignores it.** The Frostyard incus deb bundles its own qemu, OVMF,
swtpm and virtiofsd under `/usr/incus`; `/usr/incus/lib/systemd/incusd` puts
`/usr/incus/bin` first on `PATH` and sets
`INCUS_EDK2_PATH=/usr/incus/share/qemu/`. The lab host's incus lanes likewise
mount only `/usr/incus`, never the host's `/usr/bin/qemu-*` or
`/usr/share/OVMF`.

**What this means for sysexts:**

- Deltas published before this change still carry whatever qemu they pulled.
  The incus sysext's r3 shipped Debian `qemu-kvm`, `qemu-utils`, `ovmf`,
  `ipxe-qemu`, `qemu-system-gui` and `qemu-system-modules-spice` from the era
  when incus came from Debian, overlaying base's copy. r4 (#1014) drops them
  from `Packages=`, stops capturing `/etc/qemu-ifup`/`qemu-ifdown` (they now
  come from base's `qemu-system-common`), and bumps `SYSEXT_REVISION` so the
  corrected delta publishes.
- Growing base changes what future deltas omit. This change adds 24
  packages to base (~129 MB): the five top-level ones (`qemu-system-x86`,
  `qemu-utils`, `ovmf`, `ipxe-qemu`, `seabios`), `qemu-system-common`,
  `qemu-system-data`, and libraries such as `libslirp0`, `libfdt1`,
  `libpmem1`, `libnuma1` and `libasound2t64`. Checked against the published
  base-built sysexts on 2026-09-29, only three carry any of them: incus (23 of
  the 24), dev (`libasound2t64`, `libasound2-data`) and podman (`libslirp0`).
  Their next publish omits those packages, so a host that merges the new
  sysext while still on an image built before this change lacks them. For
  podman that never matters (every product ships `slirp4netns`, which depends
  on `libslirp0`). For dev it matters only on an older floe, the one product
  without ALSA. For incus it matters on an older floe or sundog, where the
  bundled qemu would lose libraries such as `libusbredirparser1t64` and
  `libnuma1`. That is why #1014, and any incus version bump, should publish
  only after these images have reached users.
- Removing any of these packages from base later is a base SHRINK: bump
  `SYSEXT_REVISION` on every sysext published against it (see "A Sysext Delta
  Is Only Valid Against the Base It Was Built On").

**History:** before this, hosts got a usable x86 qemu only as a side effect of
the incus sysext's leftover packages. Snow itself shipped only
`qemu-system-arm`: `qemu-block-extra` depends on
`qemu-system-any | qemu-utils`, and apt satisfied that with the aarch64
emulator. #1013 dropped `qemu-block-extra` and the Gluster, iSCSI and blkio
driver libraries the `# diffoscope diffs` parity list pinned alongside it
(`libgfapi0`, `libgfrpc0`, `libgfxdr0`, `libglusterfs0`, `libiscsi7`,
`libblkio1`); nothing else on snow uses them.

**Rejected alternatives:**

- A shared `virt` sysext enabled by several updex features
  (`Features=incus nsl`). updex's OR-logic `Features=` handles the download
  side, but keeping qemu out of the incus delta would mean building incus
  against base plus virt, freezing the incus delta against virt's closure (the
  previous section's failure, one layer deeper). systemd-sysext has no
  dependency concept, nsl is not a sysext, and incus does not need the
  runtime.
- Desktop product package sets only. That left floe's `systemd-vmspawn`
  without an emulator once #1014 removed incus's accidental copy, needed a
  second copy of the list, and left the shadowing hazard to a guard alone.

**Build guard (#1015):** base placement makes deltas omit the runtime in the
common case. `shared/sysext/finalize/sysext-no-base-owned.sh`, wired into
every sysext's `FinalizeScripts=`, is the backstop for the cases it misses: it
fails the build if the delta contains any glob in
`shared/sysext/base-owned-paths.txt` (`usr/bin/qemu-*`, `usr/bin/kvm`,
`usr/lib/qemu/`, `usr/lib/x86_64-linux-gnu/qemu/`, `usr/share/qemu/`,
`usr/share/OVMF/`, `usr/share/ovmf/`, `usr/share/seabios/`). A match means
the sysext pulled a family member base lacks (another emulator,
`qemu-system-gui`/`-modules-*`, `qemu-block-extra`, whose modules are locked to
one qemu build), apt upgraded a base package into the delta, or base stopped
shipping it. The incus bundle under `/usr/incus` matches none of the globs. A
pattern without wildcards (`bin/kvm`) is checked for existence explicitly,
since the shell yields it even when absent.

The finalizer also rejects every non-directory entry under the delta's
`/usr` that has the same path in its base tree (`base` or `gui-base`). This
includes dangling symlinks. mkosi
[00c7f0bc8](https://github.com/systemd/mkosi/commit/00c7f0bc8) reinstalls
every `Packages=` entry of an `Overlay=yes` image and keeps its files in
the delta. A copy shadows the base file for the whole merged `/usr`.

`test/sysext-no-base-owned-test.sh` (`validate.yml`) covers both checks:
VM runtime families, the incus bundle, base-tree copies and resolution,
dangling symlinks, the empty-list, missing-base and unmapped-`BaseTrees=`
refusals, an unlistable delta, the report limit, and wiring. `test/sysext-authoring-contract-test.sh` requires the
finalizer for any new sysext.

## Feature copy

Each shipped `.feature` has a `feature.toml` next to its
`mkosi.images/<id>/mkosi.conf`. The recipe directory is the ID; don't
repeat it in TOML. See [ADR-0061](../adr/0061-keep-feature-copy-beside-the-recipe.md).

- `name` is the display name; `summary` is a short line about what the
  extension does; `description` explains what it does and who needs it.
  Use plain text. If licensing affects the choice, say so in the description.
- `programs` is a required, nonempty array of nonblank, single-line
  plain-text names, in display order. List just the main tools by names a
  person will recognize. Check each name against what the extension installs
  (its recipe, install scripts and required payload paths), and update the
  list when that payload changes. Do not list versions, sizes, incidental
  dependencies or tools the extension only integrates with.
- `[links]` has a `project` link to the upstream project or its docs,
  a `documentation` link to a guide for the extension, or both. Use the
  extension's Frostyard guide, not the Frostyard home page. An optional
  `license` link points to the licence terms. Links must be absolute HTTPS
  URLs without credentials.
- Check copy against the Frostyard extension guide and upstream project.
  The authored program highlights are not a package inventory. Exact package
  inventories, download sizes and activation effects still need evidence tied
  to the artifact.

`python3 scripts/feature-catalog.py` checks the source files without a build.
`make ci` also tests the check and the base install hook. The base finalizer
generates `/usr/share/snosi/feature-catalog.json` after suite-specific
`RemoveFiles=` runs. The JSON has `schema_version: 1` and a `features`
object keyed by feature ID, with the validated TOML fields as values. It
is copy only: use it to enrich features already offered by updex, never
to discover installable features. In particular, the base is shared by all
products; the catalogue doesn't override product-specific visibility.
`programs` is an additive field in schema 1. Readers can ignore it or omit
just the program list if it is absent or invalid; it does not replace the
existing description or links.

## Adding a New Sysext

1. Create `mkosi.images/<name>/mkosi.conf` following the pattern above. In `Packages=`, list only packages that the build base (`base` or `gui-base`) does not ship. A postinst that runs `dpkg -i` finds the other `Depends` in the base tree.
2. Set `KEYPACKAGE` to the primary package name
3. Wire `sysext-usr-only.sh`, `sysext-strip-product-mesa.sh` (base-built sysexts only — never a gui-base one), `sysext-required-paths.sh`, `sysext-strip-icon-cache.sh`, `sysext-no-base-owned.sh`, `sysext-upholds-guard.sh`, and `sysext-reload-manager-guard.sh` through `FinalizeScripts=`, then create `mkosi.images/<name>/required-paths.txt` listing the paths that prove the sysext is complete (main binaries, dependency payload, unit files, activation drop-in, and `usr/lib/extension-release.d/extension-release.<name>` when the sysext ships a system unit); the shared checks fail the build on `/opt` payload or a missing manifest path
4. Add any extra files in `mkosi.images/<name>/mkosi.extra/`
5. If configs needed in `/etc`: create `mkosi.finalize` to capture ONLY the needed paths to `/usr/share/factory/etc/` (never all of `/etc` — see Constraints), add tmpfiles.d rules
6. Create `<name>.transfer` and `<name>.feature` in `mkosi.images/base/mkosi.extra/usr/lib/sysupdate.<name>.d/` (its own component directory — do not add to the shared `sysupdate.d/`) and add `mkosi.images/<name>/feature.toml` (see [Feature copy](#feature-copy))
7. **If the sysext ships a systemd service:** add `usr/lib/systemd/system/multi-user.target.d/10-<name>.conf` with `Upholds=<name>.service` (see [Service Activation Pattern](#service-activation-pattern-upholds) above), and ship `mkosi.extra/usr/lib/extension-release.d/extension-release.<name>` with `EXTENSION_RELOAD_MANAGER=1` (any sysext with an entry under `usr/lib/systemd/system` needs it; `sysext-reload-manager-guard.sh` fails the build without it)
8. **If the sysext ships a desktop application:** include `sysext-strip-icon-cache.sh` in `FinalizeScripts=` (all sysexts do, per the template) and list the `.desktop` file and icon in `required-paths.txt` (see [Desktop Applications in Sysexts](#desktop-applications-in-sysexts) above)
9. Add the sysext name to root `mkosi.conf` Dependencies list
10. Add a corresponding update check to `.github/workflows/check-dependencies.yml` if it has external downloads

`test/sysext-authoring-contract-test.sh`, run by `validate.yml`, derives the
repository inventory from tracked `mkosi.images/*/mkosi.conf` files containing
`Overlay=yes`; do not add a separate component list. It fails closed unless
every discovered sysext has a nonempty tracked `required-paths.txt`, exactly one
nonempty `KEYPACKAGE`, all three shared finalizers, and one same-named
component-scoped `.transfer`/`.feature` pair whose transfer selects the
component and sets `Verify=true`. It also rejects component-scoped sysupdate
metadata that has no matching tracked sysext config. The test uses synthetic
git fixtures and does not build images.

For runtime setup scripts and units shipped inside `mkosi.extra/`, do not call `systemctl enable`, `systemctl disable`, `systemctl preset`, or remove shipped paths under `/etc` from the running guest. These mutate the live `/etc` overlay and can break bootc's `/etc` merge when a staged deployment finalizes. Express service state through presets/drop-ins at build time, and use `/var` marker files for run-once behavior.
