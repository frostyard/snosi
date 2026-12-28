# Spec: Varlink interface `org.frostyard.SystemImage`

This contract governs how a program without root asks the system to download
and stage the next system image. Consumers are desktop programs such as
ChairLift, and people who use `varlinkctl`. snosi owns the socket, the units,
the polkit actions and this text. The program is the hidden command
`updex system-image-server` of `frostyard-updex` 2.7.0 or later, which runs
`/usr/libexec/bootc-update-stage`
([ADR-0054](../adr/0054-serve-system-image-updates-over-varlink.md)).

## Interface

| Item | Value |
| --- | --- |
| Socket | `/run/frostyard/org.frostyard.SystemImage`, mode 0666 |
| Units | `snosi-system-image.socket`, `snosi-system-image@.service` (one process per connection) |
| polkit action of `Upgrade` | `org.frostyard.SystemImage.upgrade` |
| polkit action without a method | `org.frostyard.SystemImage.roll-back`, for a later rollback method |

| polkit default | `upgrade` | `roll-back` |
| --- | --- | --- |
| any, inactive | `auth_admin` | `auth_admin` |
| active local session | `auth_admin_keep` | `auth_admin` |

```varlink
# Downloads and stages the newest version of the system image.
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

# Another run of the stager holds the lock. Nothing was changed.
error Busy (message: string)

# The run did not report that it completed. The system journal has the cause.
error Failed (message: string)
```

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

| Error | Meaning |
| --- | --- |
| `org.frostyard.SystemImage.Busy` | Another run holds the stager's lock, from the timer, another call or `snosi-stream`. |
| `org.frostyard.SystemImage.Failed` | The stager failed, or its last line was not a known result. An image can be staged all the same. |
| `org.varlink.service.PermissionDenied` | polkit said no, the user dismissed the question, 5 minutes passed without an answer, the caller could not be identified, or polkit could not be asked. |
| `io.systemd.InteractiveAuthenticationRequired` | The user has to authenticate, and the call did not allow the question or no authentication agent runs for the caller. |
| `org.varlink.service.ExpectedMore` | The call did not set `more`. |
| `org.varlink.service.InvalidParameter` | The call has an unknown parameter, or a value that is not `true` or `false`. `null` is refused too: leave the parameter out. |

## Rules

- polkit MUST allow the action before the stager starts. Only a caller with user
  ID 0 is not asked. An active local caller who authenticated a short time ago
  may be allowed without a new question (`auth_admin_keep`). Permission for one
  action MUST NOT allow the other, and no image ships a polkit rule for them.
- A caller other than root needs Linux 6.5 (`SO_PEERPIDFD`) and polkit 124
  (`pidfd` subjects). Without them the call is refused.
- The call takes no image, path or option. The service runs the stager without
  arguments and with a fixed environment, so a call follows the same policy,
  lock and digest checks as `bootc-update-stage.timer`.
- A connection serves one call. The service reads nothing after it.
- A message has at most 64 KiB with its final NUL. The client MUST send its call
  within 30 seconds and take each reply within 30 seconds. A call that is too
  long, too slow, not JSON or `oneway` gets no reply: the connection closes.
- A slow client can miss progress replies. A client MUST accept a `step` that it
  does not know, and MUST decide by `outcomes` and error names, never by
  `message`.
- When the client leaves while the password question is open, nothing starts.
  When it leaves later, the run continues.
- A connection that ends without a last reply means that the result is unknown
  and the run may still be going. The client MUST NOT retry by itself.
  `/run/snosi` shows the current state, not the result of that call.
- There is no time limit for a run. `varlinkctl` stops after 45 seconds without
  `--timeout=infinity`.
- Replies never hold the output of the stager, podman or bootc. The journal of
  `snosi-system-image@*.service` has it, without URLs.
- The interface has no introspection: a call to `org.varlink.service` gets
  `InterfaceNotFound`, so the socket is not in `/run/varlink/registry`.
- The socket exists only on a composefs deployment (kernel argument
  `composefs`). At most 16 connections per user and 64 in total are open.

## Turning it off on a host

Masking the socket only refuses new connections. A service instance that already
has one keeps running, so an answer to an open password question could still
start an update. Stop the instances too:

```bash
sudo systemctl mask --now snosi-system-image.socket
sudo mkdir -p /run/snosi
sudo flock /run/snosi/update-stage.lock \
  systemctl stop 'snosi-system-image@*.service'
```

`flock` waits for a running update to finish, also one from the timer or
`snosi-stream`, and then keeps the stager from starting while the instances stop.
When the last command succeeds, no call is left and none can start. Until then
the interface is not off.

To end a running update instead, for example one that hangs, leave out `flock`:
run `sudo systemctl stop 'snosi-system-image@*.service'` after the first command.
That ends every update that was started through this interface. It can leave an
image staged, also with its deployment left locked. Do not count on a later run of
the timer to repair that: it can fail and leave the deployment as it was.

The client of a stopped instance gets no last reply. The timer keeps working.

## Verification

- `test/system-image-socket-test.sh` checks the units, the link that starts the
  socket, the polkit defaults and the build guard.
- `shared/outformat/image/finalize/system-image-server.chroot` fails an image
  build whose `frostyard-updex` is older than 2.7.0 or has no
  `system-image-server` command.
- The replies and limits are tested in updex (`internal/systemimage`).

## References

- Rationale: [ADR-0054](../adr/0054-serve-system-image-updates-over-varlink.md)
- Context: [build pipeline](../design/build-pipeline.md#runtime-update-and-policy),
  [integration contracts](../integration-contracts.md#bootc-status-and-update-state)
- Program: [updex ADR-0027](https://github.com/frostyard/updex/blob/main/docs/adr/0027-run-the-system-image-stager-over-varlink.md)
