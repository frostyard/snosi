# 0078 — Ship GSConnect without background activation

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Linking a phone to Snow otherwise starts with finding and installing a GNOME
extension. Debian supplies compatible GSConnect packages on both suites, but
omitting the extension from GNOME's factory-enabled list does not stop its
session D-Bus service from bringing up LAN listeners.

## Decision

Snow and Snowfield install Debian's `gnome-shell-extension-gsconnect` without
adding it to the factory-enabled extensions. The image guards the service and
preferences entry points on effective opt-in and removes the packaged Files and
browser integration, the extension-list preferences shortcut, and the SMS and
telephone URI associations. It does not change homes or saved Shell settings.
The build rejects an unreviewed GSConnect deb and checks the installed Shell
major even though the extension is not factory-enabled.

## Consequences

Phone pairing is available without a download. It is not a background service
or a built-in SMS/telephone handler. Updating the Debian package requires
reviewing its payload and exercising off/on/off on both suites. The image's
guard does not control separately installed, user-owned copies.

## Alternatives considered

- Ship an unmodified deb: session bus activation could start its LAN service
  even in an account that had never enabled the extension.
- Remove D-Bus activation entirely: the extension uses it to start the service
  after opt-in and to open Mobile Settings.

## References

- Shapes: [GSConnect in the build pipeline](../design/build-pipeline.md#gsconnect)
  and [phone pairing](../installing.md#pair-a-phone-on-snow).
