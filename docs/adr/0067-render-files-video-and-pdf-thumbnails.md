# 0067 — Render video and PDF thumbnails in Files

- **Status:** Accepted
- **Date:** 2026-12-31

## Context

Snow and Snowfield ship Nautilus (Files) and several image thumbnailers, but
their Flatpak document viewers and media support do not install host
`/usr/share/thumbnailers` entries. Files therefore gives MP4, MOV, WebM and PDF
files the same generic icon. Sushi's Space preview is a separate feature and
does not provide Files grid thumbnails.

The thumbnail provider must work on Trixie and Forky, for an account created
on the new image and for an account carried through an update. A malformed or
very large file must fail out of process and leave the generic icon rather
than blocking Files. The existing image-preview behavior and Files' own policy
for remote locations must remain unchanged. The change must not add another
visible video player or document viewer beside the Flatpak applications.

Debian's Trixie `evince` and Forky `papers` packages both contain PDF
thumbnailers, but each package also installs a visible viewer application. The
Trixie `poppler-utils` and Forky `poppler-utils` packages instead provide the
headless renderer used by a small Files-only descriptor.

As of the Debian package metadata checked on 2026-12-31, the new unpacked
payload is:

| Suite | `ffmpegthumbnailer` | New `libffmpegthumbnailer` | `poppler-utils` delta | Total delta |
| --- | ---: | ---: | ---: | ---: |
| Trixie | 51 KiB | 279 KiB | 0 KiB | 330 KiB (0.32 MiB) |
| Forky | 58 KiB | 298 KiB | 0 KiB | 356 KiB (0.35 MiB) |

Snow already selects `cups-filters`, which depends on `poppler-utils` on both
suites, so naming `poppler-utils` directly makes the choice explicit but adds
no package payload. The table uses Debian `Installed-Size` values and excludes
shared FFmpeg and Poppler dependencies already present in the Snow closure;
it is not a promise about compressed OCI layer bytes. Its own package payload
is 723 KiB on Trixie and 867 KiB on Forky when measured in an image that did
not already install the CUPS dependency.

## Decision

Snow and Snowfield select Debian's `ffmpegthumbnailer` and `poppler-utils` on
both suites. The image verifies the provider package's standard descriptor and
then removes it, avoiding an unbounded duplicate for the same MIME types. A
Snow-owned `/usr/share/thumbnailers` descriptor maps MP4, MOV and WebM through
the package's `video/mp4`, `video/quicktime` and `video/webm` formats to a
bounded worker. Another Snow-owned descriptor maps `application/pdf` to a
bounded Poppler worker.

A user service runs before the graphical session at every login and removes
only `~/.cache/thumbnails/fail`. Successful previews, including image
thumbnails, stay in place. This invalidates generic-icon failure markers left
by an account that browsed these files before the provider was installed, so
that the existing account retries them on the updated image.

The workers pass Files' local filename, output path and requested size through
unchanged. They reject invalid sizes, files larger than 1 GiB (video) or
128 MiB (PDF), and failed or empty output; a failed worker removes its partial
output. Each decoder has a 15-second term timeout with a forced-kill grace
period and a 1 GiB virtual-address-space limit. A failure leaves Files to show
its generic icon. No code changes Nautilus settings, so its remote-folder
thumbnail policy remains in control and image thumbnailing remains unchanged.

The PDF provider uses only `poppler-utils`; the image does not select Evince or
Papers and therefore does not create a second visible Document Viewer. The
video provider package has no desktop application entry and creates no visible
player.

`test/snow-files-thumbnails.test.mjs` keeps the package boundary, descriptor,
existing-account cache migration, worker limits and failure behavior executable
in `make verify`. The
post-install hook also fails an image build if either package payload, either
worker or either provider descriptor is missing, or if the packaged video
descriptor no longer names `ffmpegthumbnailer` with the standard Files
arguments.

## Consequences

Files gets out-of-process previews for common local videos and PDFs on Trixie
and Forky without installing another visible application. Malformed and
oversized files consume bounded work and leave no partial preview.

The worker limits are deliberately conservative: a valid video over 1 GiB or a
valid PDF over 128 MiB gets no thumbnail even if a decoder could eventually
render it. Users can still open it in the selected application. The size and
worker-time bounds need adjustment only through a reviewed change and matching
failure fixtures.

A package or VM check is still required before this behavior is labelled as
proven. [The testing design](../design/testing.md#snow-files-video-and-pdf-thumbnail-validation)
defines the fresh and existing-account matrix, invalid and oversized samples,
remote-policy check and the pictures required before the label.

## Alternatives considered

- **Install Evince on Trixie and Papers on Forky:** their thumbnailer commands
  work, but the viewer payload is much larger and adds a second visible
  application to the overview, violating the product boundary.
- **Install only Poppler libraries and write a decoder:** this would duplicate
  package-owned command behavior and add more image-owned C or Python code
  without reducing the required Poppler runtime meaningfully.
- **Rely on the thumbnail service's implicit process limits:** a worker can
  still begin expensive work before the service reacts, and the policy would
  be implicit and suite-dependent instead of testable in the repository.
- **Change Files' remote-thumbnail setting:** that would override a user or
  administrator's policy and is outside this repair; the provider receives
  Files' decision unchanged.

## References

- Shapes: [architecture overview](../design/overview.md#snow-files-thumbnails)
- Shapes: [testing design](../design/testing.md#snow-files-video-and-pdf-thumbnail-validation)
- Builds on: [ADR-0037](0037-build-forky-as-a-second-suite.md)
