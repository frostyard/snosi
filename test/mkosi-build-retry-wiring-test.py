#!/usr/bin/env python3
"""Pin the mkosi retry wrapper to the approved build jobs.

`build-forky` in build.yml and `mechanics-build` in build-images.yml run the
observed failing invocations, and `test-forky` in build.yml runs the build of
`build-forky` on a pull request. `build` and `secure-build` must stay unwrapped.
The test also checks the exact inner mkosi argv, and self-tests mutations that
move or add the wrapper so the assertion cannot silently pass.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / ".github/workflows/build.yml"
IMAGES = ROOT / ".github/workflows/build-images.yml"
WRAPPER = "./scripts/mkosi-build-retry.sh mkosi"
SECURE_BUILD = """sudo TMPDIR="$TMPDIR" mkosi --profile ${{ matrix.profile }} \\
  --dependency= \\
  --dependency=base \\
  --image-version "${{ steps.version.outputs.tag }}" \\
  build"""
MECHANICS_BUILD = """sudo TMPDIR="$TMPDIR" ./scripts/mkosi-build-retry.sh mkosi --profile ${{ matrix.profile }} \\
  --dependency= \\
  --dependency=base \\
  --image-version "${{ steps.version.outputs.tag }}" \\
  build"""
FORKY_BUILD = "sudo -E ./scripts/mkosi-build-retry.sh mkosi --release forky build"
FORKY_JOBS = ("build-forky", "test-forky")


class Failed(Exception):
    pass


def fail(message: str) -> None:
    raise Failed(message)


def lines(text: str) -> list[str]:
    return text.splitlines()


def job_span(text: str, job: str) -> tuple[int, int]:
    source = lines(text)
    start = None
    for index, line in enumerate(source):
        if line == "jobs:":
            continue
        match = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
        if match:
            if match.group(1) == job:
                start = index
            elif start is not None:
                return start, index
            continue
        if start is not None and line and not line.startswith(" "):
            return start, index
    if start is None:
        fail(f"workflow has no {job!r} job")
    return start, len(source)


def job_text(text: str, job: str) -> str:
    source = lines(text)
    start, end = job_span(text, job)
    return "\n".join(source[start:end])


def step_run(text: str, job: str, step: str) -> str:
    source = lines(text)
    start, end = job_span(text, job)
    body = source[start:end]
    marker = f"      - name: {step}"
    try:
        step_at = body.index(marker)
    except ValueError:
        fail(f"{job!r} has no {step!r} step")
    try:
        run_at = next(i for i in range(step_at + 1, len(body)) if body[i] == "        run: |")
    except StopIteration:
        fail(f"{job!r} {step!r} has no run block")
    block = []
    for line in body[run_at + 1:]:
        if not line.strip():
            block.append("")
            continue
        if len(line) - len(line.lstrip(" ")) <= 8:
            break
        block.append(line[10:])
    return "\n".join(block).rstrip("\n")


def check(build: str, images: str) -> None:
    secure = step_run(images, "secure-build", "Build Image")
    mechanics = step_run(images, "mechanics-build", "Build Image")
    forky = {job: step_run(build, job, "Build forky sysexts") for job in FORKY_JOBS}

    if secure != SECURE_BUILD:
        fail(f"secure-build must stay byte-for-byte unwrapped; got {secure!r}")
    if mechanics != MECHANICS_BUILD:
        fail(f"mechanics-build must use the retry wrapper with its exact argv; got {mechanics!r}")
    for job, command in forky.items():
        if command != FORKY_BUILD:
            fail(f"{job} must use the retry wrapper with its exact argv; got {command!r}")

    for workflow, text, job in (
        ("build.yml", build, "build"),
        ("build-images.yml", images, "secure-build"),
    ):
        if WRAPPER in job_text(text, job):
            fail(f"{workflow} {job!r} must not use the retry wrapper")

    if build.count(WRAPPER) != len(FORKY_JOBS):
        fail(f"build.yml must contain one retry wrapper in each of {FORKY_JOBS}; found {build.count(WRAPPER)}")
    if images.count(WRAPPER) != 1:
        fail(f"build-images.yml must contain exactly one retry wrapper; found {images.count(WRAPPER)}")


def indent(block: str) -> str:
    return "\n".join("          " + line if line else line for line in block.splitlines())


def mutate_job(text: str, job: str, old: str, new: str) -> str:
    source = lines(text)
    start, end = job_span(text, job)
    chunk = "\n".join(source[start:end])
    old, new = indent(old), indent(new)
    if old not in chunk:
        fail(f"self-test cannot find {old!r} in {job!r}")
    chunk = chunk.replace(old, new, 1)
    return "\n".join(source[:start]) + ("\n" if start else "") + chunk + "\n" + "\n".join(source[end:])


def self_tests(build: str, images: str) -> int:
    cases = [
        ("mechanics-build loses the wrapper",
         lambda: check(build, mutate_job(images, "mechanics-build", MECHANICS_BUILD, SECURE_BUILD)),
         "mechanics-build must use the retry wrapper"),
        ("secure-build gains the wrapper",
         lambda: check(build, mutate_job(images, "secure-build", SECURE_BUILD, MECHANICS_BUILD)),
         "secure-build must stay byte-for-byte unwrapped"),
        ("build-forky loses the wrapper",
         lambda: check(mutate_job(build, "build-forky", FORKY_BUILD, "sudo -E mkosi --release forky build"), images),
         "build-forky must use the retry wrapper"),
        ("test-forky loses the wrapper",
         lambda: check(mutate_job(build, "test-forky", FORKY_BUILD, "sudo -E mkosi --release forky build"), images),
         "test-forky must use the retry wrapper"),
        ("the trixie build gains the wrapper",
         lambda: check(mutate_job(build, "build", "sudo -E mkosi build", "sudo -E ./scripts/mkosi-build-retry.sh mkosi build"), images),
         "build.yml 'build' must not use the retry wrapper"),
    ]
    for name, mutate, expected in cases:
        try:
            mutate()
        except Failed as error:
            if expected not in str(error):
                fail(f"self-test {name!r} failed for the wrong reason: {error}")
        else:
            fail(f"self-test {name!r} was not detected")
    return len(cases)


def main() -> int:
    build = BUILD.read_text()
    images = IMAGES.read_text()
    check(build, images)
    count = self_tests(build, images)
    print(f"mkosi-build-retry-wiring-test: PASSED ({count} self-test cases)")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Failed as error:
        print(f"mkosi-build-retry-wiring-test: {error}", file=sys.stderr)
        sys.exit(1)
