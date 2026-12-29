# 0059 — Keep feature copy beside the recipe

- **Status:** Accepted
- **Date:** 2026-12-29

## Context

A person choosing a feature needs to know what it does before downloading the
extension, even when they are offline. The current sysupdate `.feature`
definitions identify and configure optional extensions, but only have room for
a short description and one link. Frostyard's website also describes the
extensions.

## Decision

Write one `feature.toml` beside each extension's mkosi recipe. Put the display
name, one short summary, a description and typed links there. Use the
same-named base `.feature` as the catalogue key. Reject missing, invalid or
orphaned copy in CI. Generate a versioned JSON catalogue in the base build
from the definitions that remain after suite filtering. The TOML can later
supply a website or desktop view without another set of authored descriptions.

## Consequences

Add, rename or remove the description with the recipe and its definition.
Descriptions are updated with the base, not with an individual extension;
they must not carry download sizes, package inventories, versions or
activation claims. Those facts require separate evidence tied to the exact
artifact. The new file does not change sysupdate definitions or transfer
verification, and an older consumer can ignore it. A future consumer must
join against the features it already offers, not use this file to infer
availability on a particular product or enable anything.

## Alternatives considered

- **More fields in `.feature`:** That mixes display copy with systemd's
  configuration and relies on a format we do not own.
- **Copy in each extension image:** It wouldn't be available before download.
- **AppStream:** Useful if another software centre requires it. It doesn't
  address version-matched release facts, and isn't needed for this catalogue.

## References

- Shapes: [System extensions — Feature copy](../design/sysexts.md#feature-copy)
- Builds on: [ADR-0004 — Sysext authoring rules](0004-sysext-authoring-rules.md)
