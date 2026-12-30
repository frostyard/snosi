# Spec: Varlink interface `org.frostyard.SystemImage`

A program without root can ask the system to stage a new image or select the
previous image for the next boot. ChairLift uses `Upgrade`; `varlinkctl` can
call either method. snosi owns the socket, units, polkit actions and this
contract. The service runs the hidden command
`updex system-image-server` from `frostyard-updex` 2.8.0 or later.
`Upgrade` runs `/usr/libexec/bootc-update-stage`;
`RollBack` uses `/usr/bin/bootc` without `pkexec`.

## Interface

| Item | Value |
| --- | --- |
| Socket | `/run/frostyard/org.frostyard.SystemImage`, mode 0666 |
| Units | `snosi-system-image.socket`, `snosi-system-image@.service` (one process per connection) |
| polkit action of `Upgrade` | `org.frostyard.SystemImage.upgrade` |
| polkit action of `RollBack` | `org.frostyard.SystemImage.roll-back` |

| polkit default | `upgrade` | `roll-back` |
| --- | --- | --- |
| any, inactive | `auth_admin` | `auth_admin` |
| active local session | `auth_admin_keep` | `auth_admin` |

```varlink
# Stages a new system image or selects which installed image boots next.
interface org.frostyard.SystemImage

# Runs the system's update stager once. A new image applies at the next restart.
# The call must set "more". Every reply but the last has step; the last one has
# outcomes. Also returns org.varlink.service.PermissionDenied,
# org.varlink.service.ExpectedMore, org.varlink.service.InvalidParameter and
# io.systemd.InteractiveAuthenticationRequired.
method Upgrade(
  # Lets polkit ask the user to authenticate. Defaults to false.
  allowInteractiveAuthentication: ?bool
) -> (
  # preparing, staging or unlocking
  step: ?string,
  # What this run did, in order.
  outcomes: ?[]string,
  # A fixed text for people.
  message: string
)

# Selects the wanted image for the next boot without rebooting. Replies once.
method RollBack(
  targetDigest: string,
  expectedStagedDigest: ?string,
  allowInteractiveAuthentication: ?bool
) -> (
  rollbackQueued: bool,
  changed: bool,
  discardedStagedUpdate: bool
)

# Another system image operation holds the lock. Nothing was changed.
error Busy (message: string)

# The run did not report that it completed. The system journal has the cause.
error Failed (message: string)

# The current deployments do not match the request. Nothing was changed.
error StateChanged (message: string)
```

### Upgrade

```bash
varlinkctl call --more --timeout=infinity \
  /run/frostyard/org.frostyard.SystemImage \
  org.frostyard.SystemImage.Upgrade '{"allowInteractiveAuthentication":true}'
```

`outcomes` has the stager's result tokens without `busy`. The last entry is
`unlocked`, `nothing-new`, `held` or `going-back`; `new`, `unlocked` or both can
come before it. The
[token table](../integration-contracts.md#bootc-status-and-update-state) gives
their meaning.

### RollBack

Send a single-reply call, without `more`. Read `bootc status --format json`
first. On Snow, that command requires root.

`targetDigest` is the desired next boot: use
`status.rollback.image.imageDigest` to select the previous image or
`status.booted.image.imageDigest` to cancel a queued rollback. If an update
is staged, warn the user before requesting authentication. Only if the user
agrees to discard it, supply `expectedStagedDigest` from
`status.staged.image.imageDigest`. Both digests must be `sha256:` followed
by 64 lowercase hex digits. Omit `expectedStagedDigest` rather than setting
it to `null`; omission never authorizes discarding an update.

After authorization the service checks live status under the same lock as
`bootc-update-stage` and `snosi-stream`. It runs `bootc rollback` only if
needed, then verifies the boot order before releasing the lock. The service
never passes client values to bootc. An already satisfied request returns
`changed: false` and leaves a download-only stage alone. A successful change
reports whether a rollback is now queued and whether it discarded a staged
update. The service does not reboot or rewrite the stager's recorded result.
The lock does not coordinate with manual bootc commands.

### Errors

| Error | Meaning |
| --- | --- |
| `org.frostyard.SystemImage.Busy` | Another operation holds the lock, from the timer, another call or `snosi-stream`. |
| `org.frostyard.SystemImage.Failed` | The service could not confirm the result. Do not assume nothing changed. Refresh live status. |
| `org.frostyard.SystemImage.StateChanged` | `RollBack` found a stale or ambiguous target, an unconfirmed stage it would discard, or a staged update that could still apply even though the requested boot order already matches. Refresh live status. |
| `org.varlink.service.PermissionDenied` | polkit said no, the user dismissed the question, 5 minutes passed without an answer, the caller could not be identified, or polkit could not be asked. |
| `io.systemd.InteractiveAuthenticationRequired` | The user has to authenticate, and the call did not allow the question or no authentication agent runs for the caller. |
| `org.varlink.service.ExpectedMore` | `Upgrade` did not set `more`. |
| `org.varlink.service.InvalidParameter` | Missing required parameter, unknown parameter or invalid value. `null` is not a valid parameter value. |

## Rules

- For a caller whose user ID is not 0, polkit MUST allow the method's action
  before it runs. UID 0 bypasses polkit. Both calls accept optional
  `allowInteractiveAuthentication` (boolean, default `false`). Permission for
  one action MUST NOT allow the other, and no image ships a polkit rule for them.
- A caller other than root needs Linux 6.5 (`SO_PEERPIDFD`) and polkit 124
  (`pidfd` subjects). Without them the call is refused.
- `Upgrade` takes no image, path or stager option. The service runs the stager
  without arguments and with a fixed environment, so a call follows the same
  policy, lock and digest checks as `bootc-update-stage.timer`.
- A connection serves one call. The service reads nothing after it.
- A message has at most 64 KiB with its final NUL. The client MUST send its call
  within 30 seconds and take each reply within 30 seconds. A call that is too
  long, too slow, not JSON or `oneway` gets no reply: the connection closes.
- A slow client can miss `Upgrade` progress replies. A client MUST accept a
  `step` that it does not know, and MUST decide by result fields and error
  names, never by `message`.
- When the client disconnects before the stager or rollback command starts,
  the command does not start. Once started, it continues despite disconnect.
- A connection that ends without a last reply means that the result is unknown
  and the run may still be going. The client MUST NOT retry by itself.
  Read live bootc status before offering another `RollBack` call; the stager's
  `/run/snosi` record is not the result of that call.
- The service does not time out a started stager or rollback command.
  `varlinkctl` stops after 45 seconds without `--timeout=infinity`.
- Replies never hold the output of the stager, podman or bootc. The journal of
  `snosi-system-image@*.service` has it.
- The interface has no introspection: a call to `org.varlink.service` gets
  `InterfaceNotFound`, so the socket is not in `/run/varlink/registry`.
- The socket exists only on a composefs deployment (kernel argument
  `composefs`). At most 16 connections per user and 64 in total are open.

## Turning it off on a host

Masking the socket only refuses new connections. A service instance that already
has one keeps running, so an answer to an open password question could still
start an update or rollback. Stop the instances too:

```bash
sudo systemctl mask --now snosi-system-image.socket
sudo mkdir -p /run/snosi
sudo flock /run/snosi/update-stage.lock \
  systemctl stop 'snosi-system-image@*.service'
```

`flock` waits for the lock holder to finish, including an update from the
timer or `snosi-stream`, and keeps new operations from taking the lock while
the instances stop.
When the last command succeeds, no call is left and none can start. Until then
the interface is not off.

To interrupt a running operation instead, for example one that hangs, leave out
`flock`: run `sudo systemctl stop 'snosi-system-image@*.service'` after the
first command. That stops the service calls, not the timer. An interrupted
update can leave an image staged and locked, and an interrupted rollback can
leave the boot order changed. Read live status; do not count on the timer to
repair either state.

The client of a stopped instance gets no last reply. The timer keeps working.

## Verification

- `test/system-image-socket-test.sh` checks the units, the link that starts the
  socket, the polkit defaults and the build guard.
- `shared/outformat/image/finalize/system-image-server.chroot` fails an image
  build whose `frostyard-updex` is older than 2.8.0 or has no
  `system-image-server` command.
- The replies and limits are tested in updex (`internal/systemimage`).

## References

- Rationale: [ADR-0054](../adr/0054-serve-system-image-updates-over-varlink.md)
- Context: [build pipeline](../design/build-pipeline.md#runtime-update-and-policy),
  [integration contracts](../integration-contracts.md#bootc-status-and-update-state)
- Program: [updex system image service](https://github.com/frostyard/updex/blob/v2.8.0/docs/design/overview.md#system-image-service)
