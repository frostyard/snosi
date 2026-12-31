# 0073 — Check sandbox access before automatic Flatpak updates

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Snow and Snowfield seed their core Flatpaks with Firn and let people update
apps in Bazaar or Snow Manager. This does not schedule updates. We need
unattended updates in both the user and system installation without granting
new sandbox access, asking for a password or downloading over a metered
network.

## Decision

Start `snow-flatpak-update.timer` from a vendor Wants link in the graphical
user manager. This does not depend on first-run state, a systemd preset
replay or Bazaar being installed or started. Before reading settings or
resolving updates, use logind's display session for the worker's UID. Require
the session's `User` to match, `Class=user` and `Type=wayland` or `x11`.
Skip on an unknown classification or failed query. The timer can fire while
GDM is up, but a greeter cannot start a Flatpak check: GDM 51's dynamic
`gdm-greeter` UID is not in the low system range, and domain users can also
have high UIDs, so a UID range is not a session check.
A user mask wins. Also check Bazaar's explicit `auto-update=false` user
value in its Flatpak GLib settings keyfile. The updater does not copy or
rewrite settings.
The unset key is not a recorded opt-out.

Ship `/etc/bazaar/bazaar.yaml` with `hide-auto-update-options: true`,
[Bazaar 0.10.2's distributor option](https://gitlab.gnome.org/World/bazaar/-/blob/c81d63404be8834bbab2f4c7a7687f47a19f6e8f/docs/overview.md).
The app store has no switch for Snow's updater. Bazaar still shows its own
choice to users who previously enabled **Automatic**, until they select
**Manual**. Neither the image configuration nor Snow's background updater
turns on Bazaar's updater or changes its `auto-update` key.

Snow Manager 0.22.0 has no switch for Snow's updater. On images with
Snow's timer, **Update apps automatically** requires a newer Snow Manager
that includes [ChairLift #504](https://github.com/frostyard/chairlift/pull/504).
When a user confirms turning that switch on, Snow Manager clears a saved
Bazaar **Manual** choice, if any, with `gsettings reset`. This does not turn
on Bazaar's updater.

For users, `systemctl --user mask --now snow-flatpak-update.timer` stops
future Snow checks. The [desktop guide](../design/overview.md#automatic-flatpak-updates)
gives the `flatpak run … gsettings reset io.github.kolunmi.Bazaar auto-update`
command to clear a saved **Manual** opt-out without enabling Bazaar's updater,
and the commands to unmask and start the timer in the current session.

Use the host's libflatpak with interaction disabled, as the signed-in user.
Use its default dependency sources, like the Flatpak CLI, so a per-user app
can reuse a system-wide runtime. Do not add a Polkit grant: the existing
Flatpak policy authorizes ordinary updates for an active session. A system
runtime install or removal may need additional authorization. Flatpak
can pull runtime content before its system helper denies installation.
In `ready-pre-auth`, if a system transaction queues any new `runtime/`
install and the session is not in Debian's `sudo` group, hold the update
for Bazaar without downloading content. This includes missing extensions
even when the destination platform is installed. Resolution may still
fetch remote metadata. The pre-check does not gate per-user transactions
or system moves that require no new runtime or extension, and does not
replace Polkit. If the
system helper still denies a runtime install, stop and send the same
notice without requesting authorization. Other install errors remain
failures. Check
`/usr/libexec/snosi-network-is-metered` before fetching updates and again
before proceeding with each resolved transaction. It returns 0
only for NetworkManager's `Metered` property values 1 (yes) or 3 (guess yes).
Neither an inconclusive query nor a missing NetworkManager pauses updates.
This check is for unattended downloads, not for manual updates.

At libflatpak's `ready-pre-auth` callback, review every resolved operation
before allowing any of them to run. For each update, its old and new
metadata must agree on identity and the sandbox access they declare for the
app. For app updates, compare all keys in `Context`, `Session Bus Policy`,
`System Bus Policy`, `Accessibility Bus Policy`, `USB Devices`, `X-DConf`
and groups starting with `Policy `. This covers the access Bazaar reads in
[`bz-app-permissions.vala`](https://gitlab.gnome.org/World/bazaar/-/blob/c81d63404be8834bbab2f4c7a7687f47a19f6e8f/src/bz-app-permissions.vala)
without its UI-specific filters, along with Flatpak's other access groups.
An absent or unreadable side of the comparison is not approval. `Extra Data`
checksums, sizes and URLs describe the payload and are not compared as access
settings; libflatpak still handles fetching and verification as usual.
Compare lists of bare `shared`, `sockets`, `devices` and `features` flags as
sets. Keep raw order for lists with denies or conditions and for other
keys, since the order can change what Flatpak grants.

When an app update changes its target runtime, allow libflatpak to install
the destination and related extensions of either the moving app or the
destination. This includes app extensions with runtime-versioned branches.
Require readable identity metadata on every new runtime ref. In Flatpak
1.16.6 and 1.18.6, `flatpak_app_compute_permissions` resets the runtime's
context and bus policy before applying the app's, and X-DConf uses the
app's metadata. USB queries survive that reset. Check `USB Devices` for
runtime updates in case the ref supplies a runtime and hold a new
destination runtime with USB declarations. A related extension is mounted
as payload; its access groups are not loaded into the app's context.
Do not install apps or unrelated new runtime refs.

Allow runtime uninstalls only as supplied by libflatpak's default cleanup
after a successful update: it schedules runtimes made unused by this
transaction when they are end-of-life or match its other autoprune rules,
and excludes pinned runtimes. Do not opt in to an already-unused sweep or
queue explicit removals. Never uninstall, rebase or restart an app as part
of this check. Stop on failed installs or updates rather than continuing to
cleanup. Log errors on automatic runtime cleanup without failing an update
that already deployed. In particular, Polkit can allow an ordinary active
user to update a system app but not remove its unused runtime. Some
operations, such as a new runtime install, may already have succeeded when
a later download fails.

Do not use a preflight against one commit followed by a CLI update to
whatever happens to be latest. The transaction resolves the commits and
libflatpak verifies that the metadata it uses matches the deployed commit.

## Consequences

A change to access metadata can hold an update even if it withdraws access;
this is an equality check, not an attempt to calculate effective grants
under every override. A new extension outside a runtime move is still
held. A desktop
notification points to Bazaar; the journal names the held refs. The updater
remembers the last notified set of refs and resolved commits per user, so
successive checks do not repeat the same notice. A held ref
does not stop checks for other installed refs. The timer only covers a logged-in
graphical session and does not change the behavior of another app's updater
a user explicitly enabled. Skip a queued runtime update if libflatpak
reports that the ref is no longer installed when the updater tries to add
it; an earlier app update may have pruned it. A connection change after a transaction starts
transferring data does not cancel that transfer.

## Alternatives considered

- **Enable Bazaar's updater:** the Flathub manifest at
  [24700e8d](https://github.com/flathub/io.github.kolunmi.Bazaar/blob/24700e8d6a066a11c0825c44abcb1211a21d5ae1/io.github.kolunmi.Bazaar.yaml)
  builds [c81d6340](https://gitlab.gnome.org/World/bazaar/-/tree/c81d63404be8834bbab2f4c7a7687f47a19f6e8f).
  Its [`update-worker.c`](https://gitlab.gnome.org/World/bazaar/-/blob/c81d63404be8834bbab2f4c7a7687f47a19f6e8f/src/update-worker.c)
  holds new permissions for user review and queues the inspected commit;
  it does not show a permission prompt during a background update. It lets
  libflatpak resolve and handle runtime moves without a separate operation
  gate. Snow follows its use of libflatpak's dependency and cleanup
  behavior, but also checks the resolved dependencies for access settings.
  Bazaar's sandbox build assumes `~/.local/share/flatpak` for the per-user path and
  uses GNetworkMonitor rather than checking NetworkManager's `Metered`
  property. For example, [GLib 2.84's NetworkManager backend](https://github.com/GNOME/glib/blob/2.84.0/gio/gnetworkmonitornm.c)
  reports unmetered before `NM_STATE_CONNECTED_GLOBAL`. Snow also removed
  the old Bazaar login launcher. A host schema override alone is not a
  reliable background startup, metering or permission policy for already
  installed Bazaar versions.
- **Run `flatpak update --noninteractive` on a timer:** this supplies no
  permission approval check. Keep manual CLI and graphical updates outside
  the automatic path.

## References

- Shapes: [desktop defaults](../design/overview.md#automatic-flatpak-updates), [VM checklist](../design/testing.md#automatic-flatpak-updates-vm-check)
- Sandbox metadata: [Flatpak 1.16.6 runtime context reset and extension mounts](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-run.c), [1.16.6 flag parsing and reset](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-context.c), [1.18.6 permission parsing and reset](https://github.com/flatpak/flatpak/blob/1.18.6/common/flatpak-context.c)
- Library behavior checked in Flatpak 1.16.6: [`ready-pre-auth`](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-transaction.c), [metadata verification](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-dir.c), [Polkit defaults](https://github.com/flatpak/flatpak/blob/1.16.6/system-helper/org.freedesktop.Flatpak.policy.in)
