# 0053 — Stop distributing the notesd sysext

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

[ADR-0044](0044-retire-unused-server-sysexts.md) kept the Notes distribution
while it was still needed. The distribution retirement is separate from
stopping hosted sync and from removing the Frostnotes Flatpak listing.

## Decision

Remove the `notesd` sysext build, pin, release polling, and feature and
transfer definitions on both suites. Remove its dedicated Lodge account
build guard, not the generic sysext checks. Keep published artifacts and
leave existing extension links, application data and configuration alone.

Keep the verification policy in [ADR-0024](0024-verify-attestations-of-first-party-sysext-debs.md)
for any future attested pin. Both build jobs use `--allow-empty` to accept a
valid roster with no attested pins. This does not apply to a named pin or
permit invalid attestation metadata, a failed download or a failed verify.

## Consequences

Fresh installs no longer offer Notes. In-place updates no longer look for
new revisions of these server add-ons, even when an enablement drop-in
remains under `/etc`. On the same suite, previously linked compatible
images and their units can still load; on a suite switch an incompatible
image will not load and its missing transfer cannot relink it. Old links
and images stay on disk. See [installed behavior](../design/sysexts.md#retired-server-add-ons).

## Alternatives considered

- Mask units or remove linked files on upgrade: this would change existing
  installs and could stop an independently installed service or harm rollback.
- Keep legacy transfers in the new image: newly installed systems would
  still offer the retired add-ons.
