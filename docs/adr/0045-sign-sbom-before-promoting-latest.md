# 0045 — Sign the SBOM before promoting `latest`

- **Status:** Accepted
- **Date:** 2026-12-24

## Context

[ADR-0008](0008-digest-first-release-latest-is-promotion.md) puts SBOM attachment and signing after promotion.
That order exposes the candidate under `latest` before its SBOM is ready.
The earlier image signature check also runs before provenance is attached,
so it cannot catch key verification failures caused by that referrer.

## Decision

In `build-images.yml`, keep the immutable push, signing and validation in
place. Set up ORAS and log in, attach and sign the SBOM, attest build
provenance, and re-verify the image digest's key signature after attestation.
Only then promote that digest to `latest`. Manifest upload and the Snow tag
artifact still follow promotion. This changes the order of existing steps,
not the signature format, trust policy or release predecessor rules.

## Consequences

A failed pre-promotion step leaves `latest` untouched by that product's job,
though the immutable tag and some attachments may already exist. There is
no longer a window in which this job promotes a candidate before attaching
and signing its SBOM. An ORAS setup or login failure, or a GitHub attestation
outage, can now hold back `latest` for that product.

## Alternatives considered

- **Keep the SBOM and provenance after promotion:** rejected because a failure
  at that point cannot prevent the candidate from reaching `latest`.

## References

- Amends: [ADR-0008](0008-digest-first-release-latest-is-promotion.md) (the SBOM order and its consequence).
- Shapes: [CI/CD design](../design/ci-cd.md),
  [image publication failure runbook](../../runbooks/image-publication-failure.md).
