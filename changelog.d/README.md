# Changelog fragments

Write one plain sentence about what changes for someone using Snow. Put it in
`both/` for both Debian suites, or `trixie/` or `forky/` for that suite only.
The [path list](../.github/changelog.json) covers changes that land in Snow
and Snowfield, not docs, tests, CI, the installer or add-on contents.

## Grammar

Use the same UTF-8 Markdown format as ChairLift and Frostmail. Name the file
`<topic>-<8-hex>.md`: a lowercase topic of letters and digits joined by
hyphens, then a random eight-digit hexadecimal suffix.

```markdown
### Fixed
- The sign-in screen shows the right keyboard layout.
```

Use at least one of `### Added`, `### Changed`, `### Deprecated`, `### Removed`,
`### Fixed` or `### Security`. Each heading appears at most once and takes
one or more single-line `- ` bullets. Keep the normal case to one sentence.
Other headings, empty bullets, continuation lines and `TODO`, `TBD`, `FIXME`
and `XXX` are rejected. Use `Security` only when the change addresses a
known security problem. Fragments are public: no agent names or accounts.
Do not reuse a suffix or move or reorder notes after they ship.

## The check

`Changelog advisory` is not a required status. When users cannot notice an
in-scope change, a maintainer can apply `no-changelog` and record why in the
pull request. Do not add this check to branch protection. Run
`make changelog-check BASE=origin/main` for a strict local format check and
`make test-changelog` for the checker fixtures.

## Where the notes go

The build uses first-parent merge times from a full Git checkout. It takes
only notes from that checkout, covering the last 90 days. A one-time December
backfill maps those files to their original merge commits in `backfill.json`;
for normal changes add just the Markdown fragment. Invalid fragments are
reported and skipped, not shipped. See the [build and release contract](../docs/design/ci-cd.md#snow-whats-new).
