# 0060 — Grant vhost-vsock access at the Snow seat

- **Status:** Accepted
- **Date:** 2026-12-29

## Context

Snow already grants the active local user access to `/dev/kvm` through
systemd's udev rules. Debian keeps `/dev/vhost-vsock` at `0660 root:kvm`,
so on Snow a user could open one device but not both without `kvm` membership.
Rootless virtual machines can need both.

## Decision

On Snow and Snowfield, on both Debian suites, tag only `/dev/vhost-vsock`
for `uaccess`. Keep Debian's group and mode and add no permanent membership.
Apply the tag to both the static node and the registered `misc` device.
The shipped systemd 262.2 creates a static-node tag link at udev startup;
logind checks those links when activating the seat. The static node can
therefore receive the ACL before the first open autoloads `vhost_vsock`.
For the registered device, `73-seat-late.rules` runs the `uaccess` builtin.
Do not preload the module at boot. Do not change Floe, Sundog, or any other
device's access rules.

## Consequences

On a single-seat desktop, every program running as the active local UID can
open the device, even for a non-administrator. This includes SSH processes
of that same UID while the local session is active. An SSH-only user without
`kvm` membership does not gain access. Locking the screen alone does not
revoke access if the same session stays active. Switching users or signing
out changes who can open the device; it does not revoke already-open file
descriptors. Whether sign-out stops a VM depends separately on whether its
systemd user manager stops. Restarting a VM requires opening the devices again.

To disable this rule, link `/etc/udev/rules.d/72-snow-vhost-vsock.rules` to `/dev/null` and reboot.

## Alternatives considered

- **Keep group-only access:** requires an administrator to grant permanent access even for use at the desk.
- **Use mode `0666`:** systemd's upstream default and Fedora's build allow all users to open both devices; the seat ACL is narrower.
- **Load `vhost_vsock` at boot:** would make the registered device available sooner but load it and its dependencies on hosts that never use it; the static-node tag avoids this.

## References

- [Build pipeline](../design/build-pipeline.md#snow-vhost-vsock-access)
- systemd v262.2: [`udev_rule_line_apply_static_dev_perms`](https://github.com/systemd/systemd/blob/v262.2/src/udev/udev-rules.c), [`static_node_acl`](https://github.com/systemd/systemd/blob/v262.2/src/login/logind-seat.c), [`73-seat-late.rules`](https://github.com/systemd/systemd/blob/v262.2/rules.d/73-seat-late.rules.in)
