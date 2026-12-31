#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""The path list of build.yml names every file that a sysext build reads.

build.yml starts only for the paths in its list (ADR-0066). A missing path is
silent: a change of that file starts no build, so a pull request tests nothing
and main publishes nothing. forky-mechanics.yml had such a gap once (#1300).

This test finds the inputs itself. It starts from the files that mkosi reads by
convention and from the jobs of build.yml, follows every path that these files
name, and requires that the list matches each file it reaches. Then it drops
each entry of the list in turn, and the check must fail.
"""
from functools import lru_cache
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ".github/workflows/build.yml"
# Names in a file that can be a repository path: in shared/ or scripts/ after
# any prefix (%D/, $SRCDIR/, ./, --sandbox-tree=), or a script in the root.
REFERENCE = re.compile(r"(?<![\w-])((?:shared|scripts|mkosi\.images)/[\w.@+/-]+)|(?<![\w./-])\./([\w-]+\.sh)\b")
# Entries that no build reads, each with its reason in build.yml.
TRIGGERS = ["shared/download/package-versions.json"]
# A check of the image configurations too, which build-images.yml also runs. The
# files that it names are no sysext inputs.
LEAVES = ["check-duplicate-packages.sh"]
# Files that change often and that no sysext build reads. A match would bring
# back the builds that ADR-0066 stopped.
NOT_INPUTS = [
    "README.md",
    "docs/design/sysexts.md",
    "changelog.d/both/example-0123abcd.md",
    "flatpaks/snow.txt",
    "mkosi.profiles/snow/mkosi.conf",
    "shared/bootc-secure/mkosi.conf",
    "shared/download/forky-versions.json",
    "shared/download/image-checksums.json",
    "shared/kernel/backports/mkosi.conf",
    "shared/outformat/image/buildah-package.sh",
    "shared/packages/bootc/forky.conf",
    "shared/snow/tree/usr/share/snow/first-run/apps.json",
    "test/sysext-build-inputs-test.py",
    ".github/risk-paths.json",
    ".github/workflows/build-images.yml",
    ".github/workflows/forky-mechanics.yml",
    ".github/workflows/validate.yml",
]


def fail(message: str) -> None:
    print(f"sysext-build-inputs-test: {message}", file=sys.stderr)
    raise SystemExit(1)


def path_list(text: str, event: str) -> list[str]:
    """The entries of on.<event>.paths; [] when it has another filter."""
    block = re.search(rf"^  {event}:\n((?:    .*\n|\n)*)", text, re.MULTILINE)
    if not block or "paths-ignore:" in block[1]:
        return []
    entries = re.search(r"^    paths:\n((?:      .*\n)*)", block[1], re.MULTILINE)
    return re.findall(r'^      - "(.+)"$', entries[1], re.MULTILINE) if entries else []


@lru_cache(maxsize=None)
def glob(pattern: str) -> re.Pattern:
    """A GitHub path filter with only * and **."""
    parts = re.split(r"(\*\*|\*)", pattern)
    return re.compile("".join({"**": ".*", "*": "[^/]*"}.get(part, re.escape(part)) for part in parts))


def matches(patterns: list[str], path: str) -> bool:
    return any(glob(pattern).fullmatch(path) for pattern in patterns)


def inputs(tracked: list[str]) -> dict[str, str]:
    """Each file that a sysext build reads, with the file that names it."""
    files = set(tracked)
    # mkosi reads all mkosi.* files in the root by itself; a profile only when
    # --profile names it, and no job of build.yml does.
    todo = [(path, "mkosi") for path in tracked if path.startswith("mkosi.") and not path.startswith("mkosi.profiles/")]
    todo.append((WORKFLOW, "itself"))
    found: dict[str, str] = {}
    while todo:
        path, named_by = todo.pop()
        if path in found:
            continue
        found[path] = named_by
        if path in LEAVES:
            continue
        try:
            text = (ROOT / path).read_text()
        except (UnicodeDecodeError, FileNotFoundError):
            continue
        if path == WORKFLOW:
            text = text[text.index("\njobs:\n"):]
        for line in text.splitlines():
            if line.lstrip().startswith("#"):
                continue
            for match in REFERENCE.finditer(line):
                name = (match[1] or match[2]).rstrip("/.")
                if name in files:
                    todo.append((name, path))
                else:
                    todo += [(below, path) for below in tracked if below.startswith(name + "/")]
    return found


def check(patterns: list[str], found: dict[str, str]) -> list[str]:
    return [f"{path} (named by {found[path]})" for path in sorted(found) if not matches(patterns, path)]


def main() -> None:
    text = (ROOT / WORKFLOW).read_text()
    push, pull_request = path_list(text, "push"), path_list(text, "pull_request")
    if not push:
        fail(f"{WORKFLOW} push must have a paths list and no paths-ignore")
    if push != pull_request:
        fail(f"{WORKFLOW} push and pull_request must have the same paths")
    if odd := [entry for entry in push if re.search(r"[!?\[\]+]", entry)]:
        fail(f"this test reads only * and ** in a path: {odd}")
    if not re.search(r'^  schedule:\n(?:    #.*\n)*    - cron: "\d+ \d+ \* \* \*"$', text, re.MULTILINE):
        fail(f"{WORKFLOW} must also run each day: upstream packages change without a commit here")

    # New files too, so that the test passes before the commit that adds one.
    command = ["git", "-C", str(ROOT), "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
    git = subprocess.run(command, capture_output=True, text=True, check=True)
    tracked = [path for path in git.stdout.split("\0") if path]
    found = inputs(tracked)
    if missing := check(push, found):
        fail("a sysext build reads these files, but the paths of build.yml do not list them:\n  " + "\n  ".join(missing))
    if extra := [path for path in NOT_INPUTS if matches(push, path)]:
        fail(f"no sysext build reads these files, but the paths of build.yml match them: {extra}")
    if stale := [entry for entry in push if not matches([entry], WORKFLOW) and not any(matches([entry], path) for path in tracked)]:
        fail(f"these paths of build.yml match no file: {stale}")

    # Without an entry the check must fail, or it does not see that input.
    for entry in push:
        if entry not in TRIGGERS and not check([other for other in push if other != entry], found):
            fail(f"self-test: no file needs the entry {entry!r}; drop it, or teach this test how a build reads it")
    print(f"sysext-build-inputs-test: PASSED ({len(found)} inputs, {len(push)} paths)")


main()
