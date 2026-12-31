# 0075 — Defer scheduled updates on metered connections

- **Status:** Accepted
- **Date:** 2026-12-31

## Context

Snow and Snowfield can download large OS images, Homebrew updates and feature (sysext) updates on a
phone hotspot without the user's involvement. NetworkManager may mark the
connection metered explicitly or infer it. The same update paths should
still be available when a user chooses to spend data.

## Decision

On Snow and Snowfield, the OS, Homebrew and feature update timers start a
metering dispatcher before their existing services. The dispatcher defers
only when the system-wide NetworkManager `Metered` property is `1` (yes) or
`3` (guess yes). An unknown or unavailable answer does not defer a run.
Each timer keeps its schedule and checks again on its next run.

The dispatcher logs every deferral. It keeps a separate, boot-local marker
for the last scheduled decision so an OS deferral is visible in the MOTD
and `snosi-update-status` without making it look like a check was performed.
Homebrew and feature deferrals are visible only in the journal.

## Consequences

Manual commands and the Varlink OS and feature update paths don't use the
dispatcher. OS signature and digest verification, reboot behavior, Homebrew
user and unlink actions, the packaged feature update service's AC-power
condition, the suite-switch service, and the Floe and Sundog timers are
unchanged. An always-metered connection requires a manual update or a
change of connection; no background update forces a download. This does
not add a Snow Manager message or a desktop notification.

## Alternatives considered

- **Check inside the original services:** this would also gate a manual start
  of the same unit, including the recovery command that verifies and unlocks
  a staged image.
- **Retry when the network changes:** the existing schedule suffices and
  avoids introducing a network-change-triggered background download.

## References

- Shapes: [runtime update behavior](../design/build-pipeline.md#metered-connections),
  [update state contract](../integration-contracts.md#bootc-status-and-update-state),
  [automatic feature updates](../design/sysexts.md#automatic-sysext-updates-updex-update-timer)
- Preserves: [ADR-0025](0025-scope-strict-container-policy-to-bootc-updates.md),
  [ADR-0054](0054-serve-system-image-updates-over-varlink.md)
