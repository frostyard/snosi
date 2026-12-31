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
Flatpak policy authorizes ordinary
updates for an active session. Refusals and failures can retry at the next
check. Check `/usr/libexec/snosi-network-is-metered` before fetching updates
and again before proceeding with each resolved transaction. It returns 0
only for NetworkManager's `Metered` property values 1 (yes) or 3 (guess yes).
Neither an inconclusive query nor a missing NetworkManager pauses updates.
This check is for unattended downloads, not for manual updates.

At libflatpak's `ready-pre-auth` callback, proceed only when every resolved
operation is an update and its old and new metadata agree on identity and
sandbox access. Compare all keys in `Context`, `Session Bus Policy`,
`System Bus Policy`, `Accessibility Bus Policy`, `USB Devices`, `X-DConf`
and groups starting with `Policy `. This covers the access Bazaar reads in
[`bz-app-permissions.vala`](https://gitlab.gnome.org/World/bazaar/-/blob/c81d63404be8834bbab2f4c7a7687f47a19f6e8f/src/bz-app-permissions.vala)
without its UI-specific filters, along with Flatpak's other access groups.
An absent or unreadable side of the comparison is not approval. `Extra Data`
checksums, sizes and URLs describe the payload and are not compared as access
settings; libflatpak still handles fetching and verification as usual.

Do not use a preflight against one commit followed by a CLI update to
whatever happens to be latest. The transaction resolves the commits and
libflatpak verifies that the metadata it uses matches the deployed commit.
Never uninstall, rebase or restart an app as part of this check.

## Consequences

A change to access metadata can hold an update even if it withdraws access;
this is an equality check, not an attempt to calculate effective grants
under every override. A new related extension has no installed metadata to
compare and is held too. A desktop
notification points to Bazaar; the journal names the held refs. The updater
remembers the last notified set of refs and resolved commits per user, so
successive checks do not repeat the same notice. A held ref
does not stop checks for other installed refs. The timer only covers a logged-in
graphical session and does not change the behavior of another app's updater
a user explicitly enabled. A connection change after a transaction starts
transferring data does not cancel that transfer.

## Alternatives considered

- **Enable Bazaar's updater:** the Flathub manifest at
  [24700e8d](https://github.com/flathub/io.github.kolunmi.Bazaar/blob/24700e8d6a066a11c0825c44abcb1211a21d5ae1/io.github.kolunmi.Bazaar.yaml)
  builds [c81d6340](https://gitlab.gnome.org/World/bazaar/-/tree/c81d63404be8834bbab2f4c7a7687f47a19f6e8f).
  Its [`update-worker.c`](https://gitlab.gnome.org/World/bazaar/-/blob/c81d63404be8834bbab2f4c7a7687f47a19f6e8f/src/update-worker.c)
  holds new permissions for user review and queues the inspected commit;
  it does not show a permission prompt during a background update. Its
  sandbox build assumes `~/.local/share/flatpak` for the per-user path and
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
- Sandbox metadata groups: [Flatpak 1.16.6 access context](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-context.c), [1.18.6 metadata names](https://github.com/flatpak/flatpak/blob/1.18.6/common/flatpak-metadata-private.h)
- Library behavior checked in Flatpak 1.16.6: [`ready-pre-auth`](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-transaction.c), [metadata verification](https://github.com/flatpak/flatpak/blob/1.16.6/common/flatpak-dir.c), [Polkit defaults](https://github.com/flatpak/flatpak/blob/1.16.6/system-helper/org.freedesktop.Flatpak.policy.in)
