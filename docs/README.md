# Documentation

Docs are split by the question they answer (the shape defined by
[frostyard/core ADR-0025](https://github.com/frostyard/core/blob/main/docs/adr/0025-consolidate-repository-docs-into-docs.md)):

| Directory | Question | Contents |
| --- | --- | --- |
| [adr/](adr/) | **Why** did we choose this? | Repo-local Architecture Decision Records — immutable once accepted; superseded, never edited. Org-wide decisions live in frostyard/core instead — see [org-adrs.md](org-adrs.md) |
| [design/](design/) | **How** does it fit together? | Living documents describing the current architecture; [design/overview.md](design/overview.md) is the entry point |
| [specs/](specs/) | **What exactly** is the contract? | Precise, testable interface definitions, changed only alongside implementing code |
| [plans/](plans/) | **When/in what order** do we build? | Phased plans and their paired designs; updated as work lands |

One layer sits above this table: [`../ROADMAP.md`](../ROADMAP.md) answers
**which of these matter next, and why** — the near/mid/long-term horizons, the
bootc-only position, and what the project is deliberately not doing. It
states intent; the categories below hold the record.

## Index

### Decisions (ADRs)

- [adr/0001-var-factory-state-outcome-maps.md](adr/0001-var-factory-state-outcome-maps.md) — every build-time `/var` path is classified in per-product outcome maps, audited fail-closed in both directions (unclassified paths and stale globs)
- [adr/0002-ship-no-enablement-symlinks-in-etc.md](adr/0002-ship-no-enablement-symlinks-in-etc.md) — images ship zero unit-enablement symlinks in `/etc`; first-boot presets recreate them, with parity proven against a shipped manifest; upgrade reconciliation amended by [ADR-0046](adr/0046-preset-new-unit-names-on-upgrade.md)
- [adr/0003-runtime-etc-mutation-ban.md](adr/0003-runtime-etc-mutation-ban.md) — shipped payload files may not mutate `/etc` at runtime; enforced by payload-directory scanning with a per-line `etc-guard-allow` escape hatch
- [adr/0004-sysext-authoring-rules.md](adr/0004-sysext-authoring-rules.md) — sysexts are `/usr`-only overlays: `/opt` relocation, scoped factory-`/etc` capture, `Upholds=` activation, fail-closed `required-paths.txt` manifests
- [adr/0061-keep-feature-copy-beside-the-recipe.md](adr/0061-keep-feature-copy-beside-the-recipe.md) — **Accepted:** keep feature descriptions next to build recipes and install a generated catalogue in the base image
- [adr/0005-profiles-as-transport-kernel-selectors.md](adr/0005-profiles-as-transport-kernel-selectors.md) — profiles reduce to transport+kernel selectors via the `Dependencies=` reset idiom and ordered `Include=` fragment layering
- [adr/0006-name-triggered-publication-guards.md](adr/0006-name-triggered-publication-guards.md) — a profile is production purely by name; static textual guards pin secure posture on production profiles and forbid it on dev fixtures
- [adr/0007-frozen-contract-executable-allowlist.md](adr/0007-frozen-contract-executable-allowlist.md) — frozen contract docs get an executable form and an allowlist that fails closed in both directions, so it shrinks to empty
- [adr/0008-digest-first-release-latest-is-promotion.md](adr/0008-digest-first-release-latest-is-promotion.md) — publish by digest, sign and verify before `latest` is promoted; predecessors require the SBOM referrer or are skipped; amended by [ADR-0045](adr/0045-sign-sbom-before-promoting-latest.md)
- [adr/0009-snosi-env-var-classes.md](adr/0009-snosi-env-var-classes.md) — `SNOSI_*` variables come in three classes; security-relevant test hooks are paired/mutually gated so one stray variable is inert
- [adr/0010-credential-handoff-paths-not-bytes.md](adr/0010-credential-handoff-paths-not-bytes.md) — credentials cross the sudo boundary as mode-0600 file paths, never bytes; durable keys live in `.snosi-private/`, year-stamped
- [adr/0011-mkosi-bootstrapped-and-pin-shared.md](adr/0011-mkosi-bootstrapped-and-pin-shared.md) — mkosi runs from a repo-local checkout pinned to the workflow's action commit, bootstrapped pre-sudo
- [adr/0012-chunked-layers-cadence-xattrs-chunk-before-seal.md](adr/0012-chunked-layers-cadence-xattrs-chunk-before-seal.md) — OCI layers are chunked by changelog-derived update cadence; secure images chunk before digest sealing, never after
- [adr/0013-no-requiredby-enablement-prune-stale-requires.md](adr/0013-no-requiredby-enablement-prune-stale-requires.md) — shipped units never use RequiredBy= enablement (CI guard); the native A/B initrd's stale `.requires` pruning described there is historical (ADR-0018)
- [adr/0014-update-status-pkg-diff.md](adr/0014-update-status-pkg-diff.md) — **Accepted:** `snosi-update-status --pkg-diff` diffs local staged deployments from `packages.txt`; default status stays silent on packages
- [adr/0015-retire-native-ab-images-and-nbc-installs.md](adr/0015-retire-native-ab-images-and-nbc-installs.md) — 2026-09-30 support cutoff; original notice implementation is historical
- [adr/0016-name-kde-bootc-product-sundog.md](adr/0016-name-kde-bootc-product-sundog.md) — the KDE Plasma product is Sundog, carries Snow's immutable desktop opinions through a Wayland/SDDM/Flatpak translation, and remains bootc-only
- [adr/0017-gate-native-ab-and-nbc-disposal.md](adr/0017-gate-native-ab-and-nbc-disposal.md) — **Superseded by ADR-0018:** exact-object disposal gate for published objects
- [adr/0018-remove-native-ab-and-nbc-lanes.md](adr/0018-remove-native-ab-and-nbc-lanes.md) — bootc-only catalog and profiles; retain ISO and shared keys; Snowfield hardware gate waived, untested
- [adr/0019-no-build-time-private-keys-in-images.md](adr/0019-no-build-time-private-keys-in-images.md) — build-time private keys (ssl-cert snakeoil, SSH host keys) are removed in finalize and a build guard rejects any that remain
- [adr/0020-scope-third-party-apt-sources.md](adr/0020-scope-third-party-apt-sources.md) — the himmelblau APT source is scoped to its own build invocation, and a guard rejects new shared third-party sources
- [adr/0021-query-deployment-package-metadata.md](adr/0021-query-deployment-package-metadata.md) — **Accepted:** per-file dpkg identity links to the deployment snapshot with writable alternatives preserved
- [adr/0022-installer-graphical-and-console-boot-entries.md](adr/0022-installer-graphical-and-console-boot-entries.md) — **Accepted:** the installer ISO boots firn-gui in cage or the TUI from a GRUB menu (serial TUI always; menu default amended by [ADR-0052](adr/0052-start-the-graphical-installer-by-default.md)); the 4.5 GiB figure predates [live speech](../shared/firn-installer/README.md#start-with-speech), which adds to the shared rootfs
- [adr/0023-skip-bootloader-reconcile-without-secure-boot-support.md](adr/0023-skip-bootloader-reconcile-without-secure-boot-support.md) — **Accepted:** the bootc bootloader reconciler also skips when no shim second stage is installed and readable efivarfs has no `SecureBoot` variable (firmware without Secure Boot support)
- [adr/0024-verify-attestations-of-first-party-sysext-debs.md](adr/0024-verify-attestations-of-first-party-sysext-debs.md) — **Accepted:** pinned first-party sysext debs with attestation metadata must pass `gh attestation verify` at pin time in `check-dependencies.yml` and in every `build.yml` run, before mkosi downloads them
- [adr/0025-scope-strict-container-policy-to-bootc-updates.md](adr/0025-scope-strict-container-policy-to-bootc-updates.md) — **Proposed:** bootc updates pull with an immutable `/usr/lib/snosi/containers/bootc-policy.json`; the system policy default accepts workload images and keeps Frostyard product repositories `sigstoreSigned`
- [adr/0026-sysexts-with-system-units-reload-the-manager.md](adr/0026-sysexts-with-system-units-reload-the-manager.md) — **Accepted:** every sysext that ships a system unit sets `EXTENSION_RELOAD_MANAGER=1`, so PID 1 loads its units in the same boot; a build-time guard enforces it
- [adr/0027-seal-lockdown-into-the-secure-uki-command-line.md](adr/0027-seal-lockdown-into-the-secure-uki-command-line.md) — **Accepted:** the signed UKI command line of all four secure products is `rw composefs=?<digest> lockdown=integrity`, because linux-surface does not raise lockdown under Secure Boot and kargs.d does not reach a Type #2 UKI; amended by [ADR-0033](adr/0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md)
- [adr/0028-first-login-runs-chairlift-first-run.md](adr/0028-first-login-runs-chairlift-first-run.md) — **Accepted:** Snow and Snowfield start chairlift's first run from one image-owned XDG autostart entry (`Exec=/usr/bin/chairlift-first-run`) with an image-owned app list; Sundog and Floe have none; snow-first-setup retires; base ships the Homebrew `profile.d` file; amended by [ADR-0031](adr/0031-first-setup-retired-without-a-soak.md)
- [adr/0062-ship-small-homebrew-bundles.md](adr/0062-ship-small-homebrew-bundles.md) — **Accepted:** use small Homebrew bundles with plain Brewfiles on Snow and Snowfield
- [adr/0029-snosi-health-records-problems.md](adr/0029-snosi-health-records-problems.md) — **Accepted:** base ships the root collector `snosi-health`, which writes schema-checked `problems.json` (0644, no journal text, path or name) and `details.json` (0640 root:sudo); the stager adds `error_class`; systemd-coredump ships on all four products with `Storage=none`; the Floe sender is [ADR-0030](adr/0030-floe-sends-problem-reports-with-admin-consent.md); amended by [ADR-0032](adr/0032-sent-jsonl-pruning-and-core-file-override.md)
- [adr/0030-floe-sends-problem-reports-with-admin-consent.md](adr/0030-floe-sends-problem-reports-with-admin-consent.md) — **Accepted:** Floe alone ships `/usr/libexec/snosi-health-report` and a daily `snosi-health-report.timer`; reporting is off until `sudo snosi-health reporting on` writes `/etc/snosi-health/reporting.conf`; 20 problems a day and 1 weekly count, never a crash; `snosi-health --validate` is the 1 validator; amended by [ADR-0032](adr/0032-sent-jsonl-pruning-and-core-file-override.md)
- [adr/0031-first-setup-retired-without-a-soak.md](adr/0031-first-setup-retired-without-a-soak.md) — **Accepted:** amends ADR-0028: first-setup retired with no soak and its deb is withdrawn from APT, so a revert needs a republication first; snosi documents only the first-login gates it runs (the lab probe's gate status lives in lab)
- [adr/0032-sent-jsonl-pruning-and-core-file-override.md](adr/0032-sent-jsonl-pruning-and-core-file-override.md) — **Accepted:** amends ADR-0029 and ADR-0030 to state that only a full send prunes `sent.jsonl` and that a host core-file drop-in must sort after `50-snosi.conf`
- [adr/0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md](adr/0033-seal-the-plymouth-splash-into-the-secure-uki-command-line.md) — **Accepted:** amends ADR-0027: the sealed UKI command line appends `splash quiet` when the rootfs ships `plymouthd` (Snow, Snowfield, Sundog), keeps exactly one `lockdown=integrity`, and the dead Snow `KernelCommandLine=` line goes; wait placement amended by [ADR-0055](adr/0055-wait-for-drm-before-the-first-snow-splash.md)
- [adr/0055-wait-for-drm-before-the-first-snow-splash.md](adr/0055-wait-for-drm-before-the-first-snow-splash.md) — **Proposed:** amends ADR-0033 by including the same bounded DRM/fbcon wait in the Snow and Snowfield initramfs, without changing console or unlock policy
- [adr/0034-snow-gtk-theme.md](adr/0034-snow-gtk-theme.md) — **Accepted:** introduces the Snow theme from core's design tokens: a libadwaita palette, a recoloured Adwaita-dark GTK 3 theme, dark and Inter defaults, and a generated day/night SVG wallpaper. [ADR-0048](adr/0048-let-libadwaita-follow-the-desktop-style.md) disabled the libadwaita layer; [ADR-0068](adr/0068-restore-snow-blue-in-forky-dark-style.md) brings it back only on Forky in normal-contrast dark style.
- [adr/0064-opt-in-to-shell-setup-with-links.md](adr/0064-opt-in-to-shell-setup-with-links.md) — **Accepted:** Snow ships inert optional shell snippets enabled by per-user links and one marked startup line
- [adr/0082-offer-opt-in-terminal-icons.md](adr/0082-offer-opt-in-terminal-icons.md) — **Proposed:** add opt-in Nerd Font icons to the existing shell setup without changing its marked line
- [adr/0035-lodge-app-sysexts-declare-user-lodge.md](adr/0035-lodge-app-sysexts-declare-user-lodge.md) — **Historical:** Lodge app sysexts shipped lodge's own sysusers line and declared their units' accounts; ADR-0053 retires the dedicated guard ([#1245](https://github.com/frostyard/snosi/issues/1245))
- [adr/0036-prune-installer-isos-after-promotion.md](adr/0036-prune-installer-isos-after-promotion.md) — **Accepted:** amends ADR-0018: the ISO promote job keeps the live installer ISO and the two before it and deletes older ones, at most 30 objects a run; a larger backlog needs a maintainer dispatch
- [adr/0037-build-forky-as-a-second-suite.md](adr/0037-build-forky-as-a-second-suite.md) — the Debian release is a build input: `mkosi --release forky` builds Floe on forky beside the unchanged trixie default; suite-specific content lives in `[Match] Release=` fragments; known forky gaps are listed with evidence
- [adr/0065-keep-bootc-host-commands-on-forky.md](adr/0065-keep-bootc-host-commands-on-forky.md) — **Proposed:** keep terminal recording, priority adjustment and console network setup available on every Forky bootc product
- [adr/0038-publish-signed-forky-test-images.md](adr/0038-publish-signed-forky-test-images.md) — introduced main-only signed forky Floe test images under immutable `forky-<timestamp>` tags, never `latest`, R2 or a release; `SNOSI_BOOTC_SECURE_SUITE` selects the secure contract and tag form; ADR-0039 expands the products, ADR-0050 adds automatic publication and ADR-0051 adds automatic movement of `:forky`
- [adr/0039-publish-forky-test-images-of-every-product.md](adr/0039-publish-forky-test-images-of-every-product.md) — amends ADR-0038: `forky-publish.yml` publishes forky test images of Floe, Snow, Snowfield or Sundog, 1 product per dispatch, selected in a required choice input and mapped by a fail-closed `select` job to the `secure-build` matrix entry; ADR-0050 runs all 4 on automatic runs
- [adr/0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md](adr/0040-move-the-forky-tag-to-a-verified-forky-image-by-dispatch.md) — amends ADR-0038 and ADR-0039: a `forky-publish.yml` dispatch with `promote=true` builds nothing and moves only the moving `:forky` tag to an existing `forky-<timestamp>` digest, after a recorded plan, a Cosign check of the digest and a version check; ADR-0051 removes the lab N+1 lifecycle PASS requirement; rollback is a re-point, never a GHCR delete
- [adr/0041-queue-forky-publish-dispatches-per-product-and-mode.md](adr/0041-queue-forky-publish-dispatches-per-product-and-mode.md) — amends ADR-0039 and ADR-0040: after a lost Snowfield promotion, `forky-publish.yml` originally grouped jobs by product and mode; ADR-0051 makes publish and promote jobs for the same product share one concurrency group; ADR-0076 gives fresh automatic runs one replaceable waiting slot
- [adr/0042-switch-the-bootc-stream-with-snosi-stream.md](adr/0042-switch-the-bootc-stream-with-snosi-stream.md) — **Accepted:** base ships the root command `snosi-stream`, the supported way to move a bootc machine between the trixie and forky streams of its own product: the stager's strict-policy pull, its run lock and its locked-and-verified staging, a rollback branch for the way back, and no image reference from the user
- [adr/0043-keep-routine-tpm-unlock-retries-local.md](adr/0043-keep-routine-tpm-unlock-retries-local.md) — **Accepted:** amends ADR-0029: a `tpm_unlock` record that unlocked after fewer than 10 `PCR_CHANGED` retries (IMA measuring module loads into PCR 10 under Secure Boot, systemd's designed retry) stays local and is not reportable; 10 retries, a fallback or another TPM error still report ([#1358](https://github.com/frostyard/snosi/issues/1358))
- [adr/0044-retire-unused-server-sysexts.md](adr/0044-retire-unused-server-sysexts.md) — **Accepted:** stop building and offering the lodge, porterd and maild sysexts; preserve installed state
- [adr/0045-sign-sbom-before-promoting-latest.md](adr/0045-sign-sbom-before-promoting-latest.md) — **Accepted:** amends ADR-0008: SBOM upload and signing, provenance attestation, and key signature re-verification precede `latest` promotion
- [adr/0046-preset-new-unit-names-on-upgrade.md](adr/0046-preset-new-unit-names-on-upgrade.md) — **Accepted:** amends ADR-0002: enable-only upgrade presets apply to new unit names per scope, not new links for known names; the first upgrade seeds history from the previous snapshot and removal report
- [adr/0047-restart-incusd-when-a-refresh-changes-it.md](adr/0047-restart-incusd-when-a-refresh-changes-it.md) — **Accepted:** amends ADR-0026: after a sysext refresh the incus extension restarts `incus.service`, only when it runs another incusd than the merged one; never `incus.socket` or `incus-startup.service`
- [adr/0048-let-libadwaita-follow-the-desktop-style.md](adr/0048-let-libadwaita-follow-the-desktop-style.md) — **Accepted:** disabled Snow's user-priority libadwaita colours so native apps follow the selected style without rewriting homes. Trixie keeps the inactive import target and ships no skel import.
- [adr/0068-restore-snow-blue-in-forky-dark-style.md](adr/0068-restore-snow-blue-in-forky-dark-style.md) — **Proposed:** amends ADR-0048 on Forky only: restore Snow's palette in normal-contrast dark style without pinning the accent; seed new accounts without rewriting existing homes
- [adr/0049-switch-the-gtk-theme-with-the-desktop-style.md](adr/0049-switch-the-gtk-theme-with-the-desktop-style.md) — **Accepted:** amends ADR-0034: on trixie a user service selects the `Snow-light` theme while the desktop style is light, through a volatile dconf database below every user or administrator choice, so GTK 4.18 apps without libadwaita follow it; forky's GTK does so itself
- [adr/0050-publish-forky-images-automatically.md](adr/0050-publish-forky-images-automatically.md) — **Accepted:** amends ADR-0038, ADR-0039 and ADR-0041: `forky-publish.yml` also starts by itself, for all 4 products, on a push that starts `build-images.yml` and on a daily schedule; no repository dispatch; amended by ADR-0051 and ADR-0076
- [adr/0051-move-the-forky-tag-automatically.md](adr/0051-move-the-forky-tag-automatically.md) — **Accepted:** amends ADR-0038 to ADR-0041 and ADR-0050: a publish run moves `:forky` after the checks that move trixie's `latest`; the way back is `FORKY_HOLD` and then a `promote=true` dispatch; ADR-0076 replaces the tip check with published ancestry
- [adr/0066-build-only-what-a-change-needs-in-ci.md](adr/0066-build-only-what-a-change-needs-in-ci.md) — **Accepted:** amends ADR-0050: sysexts build at zstd level 3 and only new ones get level 19, a pull request builds each suite once and only for a sysext input, pull request jobs skip the disk cleanup, and an outdated forky job ends before the build or the packaging; ADR-0076 replaces the Forky early-exit checks
- [adr/0067-use-the-installed-keyboard-at-disk-unlock.md](adr/0067-use-the-installed-keyboard-at-disk-unlock.md) — **Accepted:** a read-only EFI partition hint selects a built-in keyboard for the signed UKI's password prompts
- [adr/0075-defer-scheduled-updates-on-metered-connections.md](adr/0075-defer-scheduled-updates-on-metered-connections.md) — **Accepted:** Snow and Snowfield defer scheduled OS, Homebrew and feature downloads on metered connections without gating manual updates
- [adr/0079-isolate-the-os-download-store.md](adr/0079-isolate-the-os-download-store.md) — **Accepted:** stager and stream switching share a recoverable private transfer cache, amended by ADR-0086 for disk-space refusals
- [adr/0086-keep-finished-downloads-after-a-space-refusal.md](adr/0086-keep-finished-downloads-after-a-space-refusal.md) — **Proposed:** keep the stager's finished download when bootc refuses to stage for lack of space
- [adr/0081-leave-ssh-off-on-new-snow-installs.md](adr/0081-leave-ssh-off-on-new-snow-installs.md) — **Accepted:** Snow and Snowfield use a new-install SSH preset with an opt-in for installer keys
- [adr/0070-render-files-video-and-pdf-thumbnails.md](adr/0070-render-files-video-and-pdf-thumbnails.md) — **Accepted:** use Debian headless video and PDF renderers with bounded Files workers, preserving image thumbnails and the remote-folder policy without adding another visible viewer
- [adr/0072-flush-bootc-deployment-writes.md](adr/0072-flush-bootc-deployment-writes.md) — **Accepted:** flush bootc deployment writes after shutdown finalization
- [adr/0083-flush-the-boot-partition-after-a-stream-rollback.md](adr/0083-flush-the-boot-partition-after-a-stream-rollback.md) — **Proposed:** sync and flush the boot device before reporting a stream rollback complete
- [adr/0084-ship-opt-in-cjk-input-engines.md](adr/0084-ship-opt-in-cjk-input-engines.md) — **Accepted:** include Mozc, Hangul and Intelligent Pinyin in Snow and Snowfield without selecting them for the user
- [adr/0053-stop-distributing-the-notesd-sysext.md](adr/0053-stop-distributing-the-notesd-sysext.md) — **Accepted:** finishes ADR-0044 by removing the notesd sysext from builds and the base catalog, without touching installed state
- [org-adrs.md](org-adrs.md) — the frostyard/core ADRs that bind this repo
- [adr/0052-start-the-graphical-installer-by-default.md](adr/0052-start-the-graphical-installer-by-default.md) — **Accepted:** the ordinary graphical entry is first and the timed GRUB default; console and speech remain available
- [adr/0054-serve-system-image-updates-over-varlink.md](adr/0054-serve-system-image-updates-over-varlink.md) — **Accepted:** introduces the base socket, units and separate polkit actions for `org.frostyard.SystemImage`; `Upgrade` runs the unchanged stager through `updex system-image-server`
- [adr/0063-ship-nsl-in-snow-and-snowfield.md](adr/0063-ship-nsl-in-snow-and-snowfield.md) — **Accepted:** ship the nsl deb on both suites; users hand off existing Homebrew installs explicitly.
- [adr/0056-use-igloo-on-forky-snow.md](adr/0056-use-igloo-on-forky-snow.md) — **Proposed:** select native Igloo on Forky Snow and Snowfield; keep the Ptyxis desktop ID and command usable across update and rollback
- [adr/0060-grant-vhost-vsock-access-at-the-snow-seat.md](adr/0060-grant-vhost-vsock-access-at-the-snow-seat.md) — **Accepted:** let the active local user on Snow and Snowfield open vhost-vsock without joining `kvm`
- [adr/0057-ship-whats-new-with-snow.md](adr/0057-ship-whats-new-with-snow.md) — **Accepted:** ship the same suite-aware notes in Snow images and GitHub releases
- [adr/0058-do-not-infer-composefs-from-kernel-warnings.md](adr/0058-do-not-infer-composefs-from-kernel-warnings.md) — **Proposed:** amends ADR-0029: skip interrupted EROFS reads and record unattributed EROFS and OverlayFS diagnostics as `other`, not `composefs`
- [adr/0059-keep-local-package-history-and-staged-notes.md](adr/0059-keep-local-package-history-and-staged-notes.md) — **Accepted:** expose staged notes and keep readable local package history
- [adr/0069-provide-stock-gtk-3-fallbacks-in-flatpak.md](adr/0069-provide-stock-gtk-3-fallbacks-in-flatpak.md) — **Proposed:** give GTK 3 Flatpaks stock Adwaita variants when the Settings portal names a Snow theme, without changing native GTK or user settings
- [adr/0071-offer-appimage-help-on-snow.md](adr/0071-offer-appimage-help-on-snow.md) — **Proposed:** offer help for both AppImage types without setting a system default
- [adr/0073-review-flatpak-permission-changes.md](adr/0073-review-flatpak-permission-changes.md) — **Proposed:** update Flatpaks automatically when sandbox access is unchanged, including supported runtime moves
- [adr/0074-offer-download-help-for-debian-packages.md](adr/0074-offer-download-help-for-debian-packages.md) — **Proposed:** offer Snow app help for Debian packages without removing installed handlers
- [adr/0076-advance-forky-without-waiting-for-main.md](adr/0076-advance-forky-without-waiting-for-main.md) — **Proposed:** coalesce waiting Forky builds and advance `:forky` using published source ancestry, not main-tip equality
- [adr/0077-offer-download-help-for-windows-programs.md](adr/0077-offer-download-help-for-windows-programs.md) — **Proposed:** offer Snow app help instead of running or extracting Windows programs by default
- [adr/0078-ship-gsconnect-without-background-activation.md](adr/0078-ship-gsconnect-without-background-activation.md) — **Proposed:** install GSConnect on Snow and Snowfield with guarded activation and no phone URI handlers
- [adr/0080-preserve-old-dpkg-file-lists.md](adr/0080-preserve-old-dpkg-file-lists.md) — **Proposed:** ship the dpkg info link in new images and save real directories on existing installs
- [adr/0085-create-remote-desktop-state-before-startup.md](adr/0085-create-remote-desktop-state-before-startup.md) — **Proposed:** pre-create private Remote Desktop credential directories on both suites
- [adr/0087-distinguish-older-default-boots.md](adr/0087-distinguish-older-default-boots.md) — **Proposed:** skip new older-image problems when bootc lists the running image first

### Design

*(formerly the `yeti/` directory — moved here per frostyard/core ADR-0025)*

- [design/overview.md](design/overview.md) — entry point: purpose, architecture, image/profile matrix, key patterns
- [design/build-pipeline.md](design/build-pipeline.md) — mkosi script phases, package relocation, verified downloads, OCI packaging
- [design/ci-cd.md](design/ci-cd.md) — workflow-by-workflow CI/CD pipeline, publishing, dependency automation
- [design/sysexts.md](design/sysexts.md) — sysext constraints, the shipped sysext set, authoring narrative (filename grammar: [core ADR-0007](https://github.com/frostyard/core/blob/main/docs/adr/0007-frostyard-sysext-filename-pattern.md))
- [design/testing.md](design/testing.md) — test framework architecture, tiers, QEMU harnesses

### Specs

- [specs/bootc-secure-lab-handoff.md](specs/bootc-secure-lab-handoff.md) — planned manual Snow bootc Firn install → signed update → rollback manifest and lab evidence contract; fixture coverage is not live proof
- [specs/system-image-varlink.md](specs/system-image-varlink.md) — the Varlink interface `org.frostyard.SystemImage`: socket, polkit actions, `Upgrade` and `RollBack`, their replies and errors

- [specs/shell-setup.md](specs/shell-setup.md) — opt-in shell loaders, ordered links and shortcut ownership

New contracts start from [specs/TEMPLATE.md](specs/TEMPLATE.md);
[native-ab-contracts.md](native-ab-contracts.md) below is historical except
for shared keys and installer ISO publication references.

### Plans

- [plans/2026-02-11-package-version-monitoring-design.md](plans/2026-02-11-package-version-monitoring-design.md)
  — **Shipped:** daily APT version monitoring.
- [plans/2026-02-19-bootc-install-testing-design.md](plans/2026-02-19-bootc-install-testing-design.md) / [plan](plans/2026-02-19-bootc-install-testing-plan.md)
  — **Shipped:** bootc install test harness and workflow.
- [plans/2026-02-19-cayo-ship-design.md](plans/2026-02-19-cayo-ship-design.md) / [plan](plans/2026-02-19-cayo-ship-plan.md)
  — **Shipped:** historical Cayo product composition.
- [plans/2026-02-23-buildah-oci-packaging.md](plans/2026-02-23-buildah-oci-packaging.md)
  — **Shipped:** Buildah OCI packaging.
- [plans/2026-02-24-sysupdate-normalize-design.md](plans/2026-02-24-sysupdate-normalize-design.md) / [plan](plans/2026-02-24-sysupdate-normalize-plan.md)
  — **Shipped:** per-sysext sysupdate drop-in directories replaced the shared directory.
- [plans/2026-02-24-tailscale-sysext-design.md](plans/2026-02-24-tailscale-sysext-design.md) / [plan](plans/2026-02-24-tailscale-sysext-plan.md)
  — **Shipped:** Tailscale sysext and sysupdate transfer.
- [plans/2026-07-03-bootc-update-validation-plan.md](plans/2026-07-03-bootc-update-validation-plan.md)
  — **Planned:** secure bootc update validation, rewritten after nbc removal.
- [plans/2026-07-13-mkosi-native-ab-root-design.md](plans/2026-07-13-mkosi-native-ab-root-design.md)
  — **Superseded:** bootc remains the supported transport.
- [plans/2026-07-14-bootc-native-ab-coexistence-plan.md](plans/2026-07-14-bootc-native-ab-coexistence-plan.md)
  — **Superseded:** coexistence shipped before native A/B and nbc retirement.
- [plans/2026-07-17-graphical-installer-plan.md](plans/2026-07-17-graphical-installer-plan.md)
  — **Superseded:** snosi-setup shipped in #424; Firn's firn-gui replaced it.
- [plans/2026-07-17-native-boot-validation-design.md](plans/2026-07-17-native-boot-validation-design.md) / [plan](plans/2026-07-17-native-boot-validation-plan.md)
  — **Shipped:** native boot validation; the nightly lane was retired.
- [plans/2026-07-20-update-api-daemon-design.md](plans/2026-07-20-update-api-daemon-design.md)
  — **Abandoned:** design only; it was never scheduled and no implementation followed #450.
- [plans/2026-08-26-cayo-floe-rename-plan.md](plans/2026-08-26-cayo-floe-rename-plan.md)
  — **In progress:** ordered server-product rename across snosi and downstream repos.
- [plans/2026-09-24-native-ab-nbc-retirement-plan.md](plans/2026-09-24-native-ab-nbc-retirement-plan.md)
  — **Superseded:** historical exact-object disposal worksheet, replaced by ADR-0018.
- [plans/2026-10-05-sundog-desktop-completeness-plan.md](plans/2026-10-05-sundog-desktop-completeness-plan.md)
  — **In progress:** desktop payload and VM validation recorded; manual laptop/Thunderbolt evidence outstanding, not waived.
- [plans/2026-10-05-sundog-flatpak-defaults-plan.md](plans/2026-10-05-sundog-flatpak-defaults-plan.md)
  — **In progress:** Phases 2, 4, 6 and Phase 3's release/embedding/docs landed; the out-of-band ISO check is deferred, not waived.
- [plans/2026-10-05-sundog-printer-support-plan.md](plans/2026-10-05-sundog-printer-support-plan.md)
  — **Shipped:** KDE's recommended printer helpers, with package and static checks.
- [plans/2026-10-29-container-policy-scope-plan.md](plans/2026-10-29-container-policy-scope-plan.md)
  — **In progress:** Phases 1-3 and the Phase 1-2 lab proof landed (Snow and Floe,
  Secure Boot); Phase 4 is unproven. Diagnosis, workaround, scoped policy (ADR-0025) and
  rootless-rule removal (#1265) are recorded.
- [plans/ab-deploy-checklist.md](plans/ab-deploy-checklist.md)
  — **Superseded:** native A/B production-deploy checklist.

### Contracts and runbooks (indexed in place)

Pre-existing docs kept at their original paths; categorize opportunistically
when next rewritten.

- [native-ab-contracts.md](native-ab-contracts.md) — historical native OS contract; §7 public keys and installer ISO publication remain in use
- [integration-contracts.md](integration-contracts.md) — cross-tool producer→consumer contract map with fragility ratings
- [bootc-secure-assembly-compatibility.md](bootc-secure-assembly-compatibility.md) — assemble-uki.sh compatibility contract with the suite-specific bootc pins
- [bootc-secure-operations.md](bootc-secure-operations.md) — normative secure-bootc operations runbook (pinned by `test/bootc-secure-docs-test.sh`)
- [native-ab-publication.md](native-ab-publication.md) — historical native OS publication; ISO publication sections still apply
- [native-ab-capacities.md](native-ab-capacities.md) — historical native OS partition measurements
- [nbc-to-bootc-migration.md](nbc-to-bootc-migration.md) — operator runbook: legacy nbc hosts → bootc
- [installing.md](installing.md) — user-facing installation guide for published images
- [snosi-kargs.md](snosi-kargs.md) — persistent custom kernel arguments on secure installs
- [himmelblau.md](himmelblau.md) — Microsoft Entra ID login with the himmelblau sysext and `snosi-himmelblau-setup`
- [../runbooks/image-publication-failure.md](../runbooks/image-publication-failure.md) — on-call triage for a failed/stalled secure-build publish (push/sign/verify/validate/promote)
- [postmortem-template.md](postmortem-template.md) — blameless postmortem template; pair with [.github/ISSUE_TEMPLATE/incident_report.md](../.github/ISSUE_TEMPLATE/incident_report.md)

### Process and governance (indexed in place)

- [../ROADMAP.md](../ROADMAP.md) — direction and horizons; the layer above `adr/` and `plans/`
- [org-adrs.md](org-adrs.md) — org-wide frostyard/core ADRs binding snosi
- [risk-tiers.md](risk-tiers.md) — PR risk-tier classification
- [review-rubric.md](review-rubric.md) — PR review rubric
- [SECURITY-AI.md](SECURITY-AI.md) — security boundaries for AI contributors
- [AI-QUALITY-ASSURANCE.md](AI-QUALITY-ASSURANCE.md) — how existing CI doubles as the agent-quality dashboard
- [copilot-automation-secret.md](copilot-automation-secret.md) — the canonical `COPILOT_ASSIGNMENT_TOKEN` secret
- [metrics/README.md](metrics/README.md) — delivery-metrics definitions and their `gh`/`jq` queries

### Historical records (point-in-time; not updated)

- [fable-audit.md](fable-audit.md) — 2026-07-01 repository + running-system audit; historical narrative, path references reflect the tree at audit time (including the former `yeti/`)
- [2026-07-03-bootc-migration-record.md](2026-07-03-bootc-migration-record.md) — record of the day the bootc path was first fully validated
- [native-ab-prototype-history.md](native-ab-prototype-history.md) — historical native A/B build journal and installer prototype
- [OCIFIX.md](OCIFIX.md) — record of the PAX-header/OCI-layer problem and its fix

## Conventions

- **New docs start from their category's `TEMPLATE.md`** (in each directory).
- New repo-local decision → new ADR in `adr/` with the next number; if it
  reverses an old one, mark the old one `Superseded by NNNN` rather than
  editing it. Decisions binding more than this repo go to frostyard/core,
  plus a line in [org-adrs.md](org-adrs.md).
- Design docs are updated in place to always reflect reality.
- Specs change only alongside the code that implements them.
- Cross-links between categories are mandatory in both directions.
- Adding a doc means adding it to the index above.
