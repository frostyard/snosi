# 0066 — Build only what a change needs in CI

- **Status:** Accepted; amended by [ADR-0076](0076-advance-forky-without-waiting-for-main.md) (replace the Forky early-exit checks with queue coalescing)
- **Date:** 2026-12-30

## Context

CI runs were long and waited for each other. The figures below come from the
last 1,000 workflow runs and their job logs (2026-12-28 23:22 UTC to 2026-12-30
19:52 UTC, about 413 runner hours), read with `gh run list` and `gh api`.

- No job waited more than 2 minutes for a runner. Runs waited for the run
  before them in their concurrency group: 30 minutes (median) for the sysexts
  on main and 38 for the forky images.
- A sysext build took about 54 minutes for each suite. `zstd -19` took 66 to 81
  percent of that. Of 930 sysexts that 16 main runs built, 6 were new; repogen
  skipped the others.
- A pull request built the sysexts 3 times: trixie, then forky after it in
  `build.yml`, and forky again in `forky-mechanics.yml`. The run took 115
  minutes (median). 31 of 55 such runs had no change to a sysext input.
- The disk cleanup took about 3 minutes in each job. The runners had 86 GB free
  before it (21 job logs).
- 35 of 77 forky publish jobs never reached the push, mostly because main had
  moved on. They took 22 runner hours.

## Decision

**Compression.** Each sysext sets `CompressLevel=3`. Before the publish step,
`scripts/recompress-new-sysexts.sh` gives level 19 to each sysext whose identity
the public `ext/<name>/SHA256SUMS` does not list. It does not check the
signature of that list, because the answer selects only the compression:
repogen still reads the signed list and decides what to publish.

**1 build for each suite on a pull request.** `build.yml` builds trixie in
`build` and forky in the new job `test-forky`, side by side. `build-forky`
publishes, so it runs only outside pull requests and still needs `build`.
`forky-mechanics.yml` builds the sysexts nightly and on dispatch, not on pull
requests.

**Paths.** `build.yml` starts on a push or a pull request only for the files
that a sysext build reads, and also each day at 03:15 UTC.
`test/sysext-build-inputs-test.py` derives those files from the configuration
and fails when the list misses one.

**Disk cleanup.** Pull request jobs and `forky-mechanics.yml` do not clean the
disk. The publishing jobs still do. Every one of these jobs prints its free
space at the end, and that decides whether the publishing jobs need the cleanup.

**Outdated forky jobs.** Each product's job in `forky-publish.yml` also reads the
head of main at its start and before the packaging. When main has moved on, the
job skips the rest and ends normally.

## Consequences

- An input that the test cannot see (a path built at run time, a new way to name
  a file) can still be missed. The daily run then builds it, up to a day later.
- A new upstream version reaches users with the next daily run or input change,
  not with the next merge of any kind.
- A sysext whose `SHA256SUMS` cannot be read gets level 19. If that happens to
  all of them, the run takes as long as before. The lookups share a limit of 2
  minutes, so a repository that does not answer cannot use up the job.
- A sysext built with `just sysexts` is larger than the published one.
- The early checks change nothing about what is published: main never goes back
  to an older commit, so the check before the push would have stopped the same
  jobs. But a head that cannot be read now fails the job before the build.
- A runner with a smaller disk can fail a pull request job with "No space left
  on device". Put the cleanup back then.

## Alternatives considered

- **`mkosi --compress-level=3` in CI only:** the value of each sysext wins over
  the command line, so it has no effect.
- **Build only the sysexts that a change touches:** most share the base tree and
  the finalize scripts, and an APT update has no change to look at.
- **A positive path list for `forky-mechanics.yml`:** it had one, which missed the
  bootc pin ([#1300](https://github.com/frostyard/snosi/issues/1300)). That list
  had no test that derives the inputs.
- **Cancel an outdated forky run:** [ADR-0050](0050-publish-forky-images-automatically.md)
  rejects it, because a cancel can come between push and signature.
- **More or larger runners, or a cache of the base image:** jobs do not wait for
  runners, and the base and tools take about 2 minutes of a build.

## References

- Amends: [ADR-0050](0050-publish-forky-images-automatically.md) (2 more reads of
  the head of main in each job).
- Builds on: [ADR-0037](0037-build-forky-as-a-second-suite.md).
- Shapes: [CI/CD](../design/ci-cd.md), [sysexts](../design/sysexts.md),
  [testing](../design/testing.md).
- Enforced by: `test/build-workflow-permissions-test.py`,
  `test/sysext-build-inputs-test.py`, `test/recompress-new-sysexts-test.sh`,
  `test/sysext-authoring-contract-test.sh`, `test/forky-publish-workflow-test.py`.
