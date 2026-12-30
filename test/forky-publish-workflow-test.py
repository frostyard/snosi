#!/usr/bin/env python3
"""Gate for .github/workflows/forky-publish.yml (ADR-0038, ADR-0039, ADR-0040,
ADR-0041, ADR-0050, ADR-0051).

The forky publish workflow signs and publishes forky test images of Floe,
Snow, Snowfield and Sundog, all 4 on an automatic run and 1 product per
dispatch, or moves the moving `:forky` tag of 1 product to an already
published forky test image. It must:

  0. take a required choice input `profile` with exactly the 4 products, and
     map it in a `select` job (main gate, a token that only reads, no
     checkout, no secret) to exactly 1 matrix entry on a dispatch and to all 4
     on any other event, from a fixed table equal to the build-images.yml
     secure-build matrix, and to none when main has moved on; take a boolean `promote` (default false) and a
     string `source_tag` (default ""), and refuse a non-empty source_tag
     without promote in `select`; the inputs reach a script only through env,
     never by interpolation into a run: script. The self-test also runs both
     scripts of the job;
  1. run only on a push to main, 1 daily schedule and workflow_dispatch, never
     on a repository dispatch, which a token without actions: write can send
     (ADR-0050), only from main, in the native-build
     environment, with SNOSI_BOOTC_SECURE_SUITE=forky for the whole job; the
     push ignores only what build-images.yml ignores, and builds on every
     other change that build-images.yml builds on (ADR-0050);
  2. never move latest, upload R2 manifests or record a release tag: no step
     runs promote-published-image.sh or manifestmv.sh, or uses the R2 upload
     or upload-artifact actions, and no command names a :latest reference;
  3. build with `mkosi --release forky`, push and verify only the
     forky-<timestamp> tag, keep IMAGE_VERSION at the 14-digit version, and
     pass the suite through every sudo call of a suite-aware script;
  4. keep the steps of build-images.yml secure-build in the same order, with
     the same pinned actions, minus the trixie-only kernel guard and the steps
     of item 2, plus one summary step at the end (drift guard). 1 step is added before the push: it reads the
     head of main, and when that is not the commit of the run, the push and
     every step that needs it are skipped (ADR-0050). The move of :forky takes
     the place of the move of latest, after the same checks, and only when
     FORKY_HOLD has no value and the head of main, read again, is still the
     commit of the run (ADR-0051);
  5. skip forky-publish when promote is true, and run forky-promote only when
     it is true: main gate, native-build, only contents: read and
     packages: write (no id-token, no attestations), no expression inside a
     run: script, a ^forky-[0-9]{14}$ check of source_tag, then the plan in
     the step summary, the Cosign verification of the digest, the version
     check of that digest and the :forky move, in this order; the move is the
     only registry write, and no step names latest;
  6. set 1 concurrency group on each writing job, made of the workflow and the
     product and the same for publish and promote, which both write :forky
     (ADR-0051), and 1 for the workflow, made of all automatic runs, of all
     promotions of 1 product, or of 1 dispatch that publishes. No group cancels
     a started job
     (cancel-in-progress false) or replaces a waiting one (queue max): GitHub
     replaces in the order of arrival, not of the commits (ADR-0041,
     ADR-0050);
  7. keep fail-fast false, so that a failed product cannot cancel another one
     between push and signature, build at most 2 products at a time, because
     trixie shares the runners, and stop a hung build before the push.

It also holds the forky-freshness job of nightly-compliance.yml to its text and
runs its script against recorded API answers (ADR-0050, ADR-0051).

The parse is line based on purpose, as in workflow-pins-test.py: CI python may
not ship PyYAML. The self-test mutates the real workflow and requires each
mutation to fail, so every check can fail.
"""

import datetime
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github/workflows"
FORKY = WORKFLOWS / "forky-publish.yml"
BUILD_IMAGES = WORKFLOWS / "build-images.yml"
NIGHTLY = WORKFLOWS / "nightly-compliance.yml"
FRESHNESS = ROOT / "shared/bootc-secure/ci/check-forky-freshness.sh"
MAKEFILE = ROOT / "Makefile"
VALIDATE = WORKFLOWS / "validate.yml"
COMMAND = "python3 ./test/forky-publish-workflow-test.py"
PREFIX = "forky-publish-workflow-test:"

JOB = "forky-publish"
SELECT_JOB = "select"
PROMOTE_JOB = "forky-promote"
HELPER_TEST = "./test/bootc-secure-forky-promotion-test.sh"
PRODUCTS = ["floe", "snow", "snowfield", "sundog"]
SELECT_ENV = "          PROFILE: ${{ inputs.profile }}"
PROMOTE_ENV = "          PROMOTE: ${{ inputs.promote }}"
SOURCE_TAG_ENV = "          SOURCE_TAG: ${{ inputs.source_tag }}"
SOURCE_TAG_REFUSAL = "if [[ $PROMOTE != true && -n $SOURCE_TAG ]]; then"
EVENTS = {"push", "schedule", "workflow_dispatch"}
PUBLISH_GATE = "github.event_name != 'pull_request'"
PROMOTE_GATE = "github.event_name == 'workflow_dispatch'"
# build-images.yml may ignore these and forky-publish.yml not: its own file
# (a repair of it must publish), and build-mechanics.yml, whose entry goes
# away with that workflow. Building on more than trixie does is harmless.
PUSH_ONLY_IMAGES_IGNORES = {
    ".github/workflows/forky-publish.yml",
    ".github/workflows/build-mechanics.yml",
}
PUBLISH_GROUP = "      group: ${{ github.workflow }}-${{ matrix.profile }}-publish"
PROMOTE_GROUP = "      group: ${{ github.workflow }}-${{ needs.select.outputs.profile }}-publish"
PROMOTE_NAME = "    name: forky-promote (${{ needs.select.outputs.profile }})"
QUEUE = "      queue: max"
NO_CANCEL = "      cancel-in-progress: false"
RUN_CONCURRENCY = [
    "  group: ${{ github.workflow }}-${{ github.event_name != 'workflow_dispatch' && 'automatic' || "
    "inputs.promote && format('promote-{0}', inputs.profile) || github.run_id }}",
    "  queue: max",
    "  cancel-in-progress: false",
]
SELECTED = "needs.select.outputs.matrix != '[]'"
STRATEGY = ["      fail-fast: false", "      max-parallel: 2", "      matrix:"]
JOB_TIMEOUT = "    timeout-minutes: 120"
STEP_TIMEOUT = "        timeout-minutes: 45"
FRESHNESS_JOB = """\
  forky-freshness:
    name: The forky tag moved in the last 3 days
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      actions: read
      contents: read
    steps:
      - name: Checkout repository
        uses: actions/checkout@SHA
        with:
          persist-credentials: false

      - name: Require a recent move of the forky tag of each product
        env:
          GH_TOKEN: ${{ github.token }}
        run: ./shared/bootc-secure/ci/check-forky-freshness.sh
"""
# The only lines that may name an input, and how often each appears: the
# select step's env, the env of the source tag step of forky-promote, and the
# job conditions that pick forky-publish or forky-promote.
INPUT_LINES = {
    SELECT_ENV: 1,
    PROMOTE_ENV: 1,
    SOURCE_TAG_ENV: 2,
    RUN_CONCURRENCY[0]: 1,
    "        if: ${{ !inputs.promote }}": 1,
    "      !inputs.promote &&": 1,
    "      inputs.promote": 1,
}
PROMOTE_STEPS = [
    "Checkout repository",
    "Validate the source tag",
    "Log in to ghcr.io",
    "Install Cosign",
    "Resolve the source digest and record the plan",
    "Verify the signature of the source digest",
    "Check the image version of the source digest",
    "Move the forky tag to the verified digest",
    "Record the forky tag move",
]
SOURCE_STEP, RESOLVE_STEP, VERIFY_STEP, VERSION_STEP, MOVE_STEP, RECORD_STEP = (
    PROMOTE_STEPS[1], PROMOTE_STEPS[4], PROMOTE_STEPS[5], PROMOTE_STEPS[6], PROMOTE_STEPS[7], PROMOTE_STEPS[8],
)
SOURCE_PATTERN = "re='^forky-[0-9]{14}$'"
SOURCE_MATCH = "if [[ ! $SOURCE_TAG =~ $re ]]; then"
PLAN_LINES = [
    'echo "- Product: \\`$PROFILE\\`"',
    'echo "- Source tag: \\`$IMAGE:$SOURCE_TAG\\`"',
    'echo "- Target digest: \\`$IMAGE@$digest\\`"',
    'echo "- Previous :forky digest: \\`$previous\\`"',
]
VERIFY_COMMAND = 'cosign verify --new-bundle-format=false --key cosign.pub "$IMAGE@$DIGEST"'
VERSION_COMMAND = './shared/outformat/image/check-image-version.sh "docker://$IMAGE@$DIGEST" "$VERSION" "$AUTH_FILE"'
MOVE_COMMAND = './shared/bootc-secure/ci/promote-forky-image.sh "$IMAGE" "$DIGEST" "$AUTH_FILE"'
RESOLVED_DIGEST = "          DIGEST: ${{ steps.resolve.outputs.digest }}"
SOURCE_VERSION = "          VERSION: ${{ steps.source.outputs.version }}"
# Text that marks a registry write. In forky-promote only the move step may
# hold one.
REGISTRY_WRITES = [
    "promote-forky-image.sh",
    "promote-published-image.sh",
    "push-immutable-image.sh",
    "skopeo copy",
    "skopeo delete",
    "cosign sign",
    "cosign attest",
    "cosign attach",
    "oras attach",
    "oras push",
    "oras tag",
    "buildah push",
    "podman push",
    "docker push",
    "crane ",
    "regctl ",
    "attest-build-provenance",
    "gh api",
]
SELECT_JSON = "'$matrix + [{profile: $profile, description: $description}]')"
SELECT_EVENT_ENV = "          EVENT_NAME: ${{ github.event_name }}"
CURRENT_ENV = "          CURRENT: ${{ steps.head.outputs.current }}"
# The rule of ADR-0050: publish only while the commit of the run is the head of
# main. The same script runs before the builds and right before the push, and,
# to end an outdated job early (ADR-0066), at the start of each product's job
# and before the packaging.
SELECT_HEAD_STEP = "Read the head of main before the builds"
BUILD_HEAD_STEP = "Read the head of main before the build"
PACKAGE_HEAD_STEP = "Read the head of main before the packaging"
PUSH_HEAD_STEP = "Read the head of main before the push"
HEAD_STEP_CODE = [
    "        env:",
    "          GH_TOKEN: ${{ github.token }}",
    "        run: |",
    "          set -euo pipefail",
    '          head=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq .object.sha)',
    """          [[ $head =~ ^[0-9a-f]{40}$ ]] || { echo "::error::cannot read the head of main: '$head'" >&2; exit 1; }""",
    "          current=false",
    '          [[ $head != "$GITHUB_SHA" ]] || current=true',
    '          echo "current=$current" >> "$GITHUB_OUTPUT"',
    '          echo "- This run: \\`$GITHUB_SHA\\`; head of main: \\`$head\\`" >> "$GITHUB_STEP_SUMMARY"',
]
SELECT_HEAD_KEYS = ["        id: head", "        if: ${{ !inputs.promote }}"]
BUILD_HEAD_KEYS = ["        id: before_build"]
IF_BUILDS = "        if: steps.before_build.outputs.current == 'true'"
PACKAGE_HEAD_KEYS = ["        id: before_package", IF_BUILDS]
IF_PACKAGES = "        if: steps.before_package.outputs.current == 'true'"
PUSH_HEAD_KEYS = ["        id: head", IF_PACKAGES]
# The first step that only a packaged image needs: it writes the signing keys.
FIRST_PACKAGED = "Materialize protected bootc signing credentials"
CLEANUP_STEP = "cleanup build output"
# The second line of the push and of every step that needs its digest.
IF_CURRENT = "        if: steps.head.outputs.current == 'true'"
FIRST_CURRENT, LAST_CURRENT = "Push immutable version tag", "Re-verify key signature after attestation"
SELECT_PERMISSIONS = ["      contents: read"]
SELECT_STEP = "Select the products"
SELECT_FALLBACK = re.compile(r"^\s+\*\) echo \"::error::[^\"]*\" >&2; exit 1 ;;$")
TABLE_ROW = re.compile(r'^\s+([a-z0-9-]+)\) description="([^"]*)" ;;$')
MATRIX_INCLUDE = "        include: ${{ fromJSON(needs.select.outputs.matrix) }}"
LATEST_STEP = "Promote validated digest to latest"
OMITTED_STEPS = [
    LATEST_STEP,
    "Refuse a kernel downgrade from latest",  # trixie :latest only
    "Move manifests",
    "Upload manifests to R2",
    "Record snow tag for release job",
    "Upload snow tag artifact",
]
SUMMARY_STEP = "Record the forky test image"
PUBLISH_PERMISSIONS = [
    "      contents: read", "      packages: write", "      id-token: write", "      attestations: write",
]
# In forky-publish these 3 steps take the place of LATEST_STEP (ADR-0051). None
# of their conditions names a status function, so Actions' default success gate
# stays.
MOVE_HEAD_STEP = "Read the head of main before the move of forky"
MOVE_HEAD_KEYS = [
    "        id: before_move",
    "        if: vars.FORKY_HOLD == '' && steps.head.outputs.current == 'true'",
]
HELD_STEP = "Keep the forky tag, held by FORKY_HOLD"
HELD_STEP_CODE = [
    "        if: vars.FORKY_HOLD != '' && steps.head.outputs.current == 'true'",
    "        id: held",
    '        run: echo "::notice::the forky tag did not move, held by FORKY_HOLD"',
]
SUMMARY_ENV = [
    "          CURRENT: ${{ steps.head.outputs.current }}",
    "          HELD: ${{ steps.held.outcome }}",
    "          MOVED: ${{ steps.move.outcome }}",
]
IF_MOVES = "        if: steps.resolve.outputs.previous != steps.resolve.outputs.digest"
FORKY_STEP = "Promote validated digest to forky"
FORKY_STEP_CODE = [
    "        if: steps.before_move.outputs.current == 'true'",
    "        id: move",
    "        env:",
    "          IMAGE: ghcr.io/${{ github.repository_owner }}/${{ matrix.profile }}",
    "          DIGEST: ${{ steps.push.outputs.digest }}",
    "        run: |",
    '          AUTH_FILE="${DOCKER_CONFIG:-$HOME/.docker}/config.json"',
    "          ./shared/bootc-secure/ci/promote-forky-image.sh \\",
    '            "$IMAGE" "$DIGEST" "$AUTH_FILE"',
]
# Steps whose text differs from secure-build on purpose: the forky build, the
# forky tag and 14-digit version, the suite under sudo, and comments that
# named latest. Every other shared step must be byte-identical to secure-build,
# so the credential checks, Flatpak label checks, smoke test, nbc refusal,
# SBOM, signing and verification steps cannot drift.
VARIED_STEPS = {
    "Generate version tag",
    "Build Image",
    "Package image",
    "Check image version annotation",
    "Validate locally assembled secure artifact",
    "Push immutable version tag",
    "Check image version annotation on pushed digest",
    "Validate policy-copied secure artifact",
    "Re-verify key signature after attestation",
}
FORBIDDEN_TEXT = [
    "promote-published-image.sh",
    "manifestmv.sh",
    "r2-upload-action",
    "actions/upload-artifact",
    "create-github-release.sh",
]
# Scripts that read SNOSI_BOOTC_SECURE_SUITE. Under sudo the variable must be
# passed explicitly: sudo resets the environment.
SUITE_AWARE = [
    "buildah-package.sh",
    "push-immutable-image.sh",
    "bootc-secure-artifact-test.sh",
    "assemble-uki.sh",
    "verify-published-image.sh",
]
SUITE_PASS = 'SNOSI_BOOTC_SECURE_SUITE="$SNOSI_BOOTC_SECURE_SUITE"'
TAG = "${{ steps.version.outputs.tag }}"
VERSION = "${{ steps.version.outputs.version }}"

STEP_NAME = re.compile(r"^      - name: (.+?)\s*$")
TOP_KEY = re.compile(r"^([A-Za-z_][A-Za-z0-9_-]*):")
JOB_KEY = re.compile(r"^  ([A-Za-z0-9_-]+):\s*$")


def block(lines: list[str], start: int, indent: int) -> list[str]:
    """Lines after lines[start] that are indented deeper than indent."""
    out = []
    for line in lines[start + 1 :]:
        if line.strip() and len(line) - len(line.lstrip(" ")) <= indent:
            break
        out.append(line)
    return out


def top_block(lines: list[str], key: str) -> list[str] | None:
    for index, line in enumerate(lines):
        if line.rstrip() == f"{key}:":
            return block(lines, index, 0)
    return None


def job_block(lines: list[str], name: str) -> list[str] | None:
    jobs = top_block(lines, "jobs")
    if jobs is None:
        return None
    for index, line in enumerate(jobs):
        if line == f"  {name}:":
            return block(jobs, index, 2)
    return None


def steps(job: list[str]) -> list[tuple[str, list[str]]]:
    try:
        start = job.index("    steps:")
    except ValueError:
        return []
    result: list[tuple[str, list[str]]] = []
    for line in job[start + 1 :]:
        match = STEP_NAME.match(line)
        if match:
            result.append((match.group(1), [line]))
        elif result:
            result[-1][1].append(line)
    return result


def code(lines: list[str]) -> list[str]:
    """Drop YAML and shell comment lines; keep everything else."""
    return [line for line in lines if not line.lstrip().startswith("#")]


def commands(lines: list[str]) -> list[str]:
    """Join backslash-continued lines into logical shell commands."""
    out: list[str] = []
    current = ""
    for line in code(lines):
        stripped = line.strip()
        if stripped.endswith("\\"):
            current += stripped[:-1] + " "
            continue
        out.append(current + stripped)
        current = ""
    if current:
        out.append(current)
    return out


def ignored_paths(on: list[str]) -> list[str]:
    """The push paths-ignore entries of an on: block."""
    if "  push:" not in on:
        return []
    push = block(on, on.index("  push:"), 2)
    if "    paths-ignore:" not in push:
        return []
    ignored = block(push, push.index("    paths-ignore:"), 4)
    return [line.strip().removeprefix("- ").strip('"') for line in code(ignored) if line.strip()]


def check_triggers(on: list[str], images_on: list[str]) -> list[str]:
    errors: list[str] = []
    events = {m.group(1) for line in on if (m := re.match(r"^  ([A-Za-z_]+):", line))}
    if events != EVENTS:
        errors.append(f"triggers must be exactly {sorted(EVENTS)}; found {sorted(events)}")
    push = code(block(on, on.index("  push:"), 2)) if "  push:" in on else []
    if [line for line in push if not line.startswith("      ")] != ["    branches: [main]", "    paths-ignore:"]:
        errors.append("the push trigger must hold only branches: [main] and paths-ignore")
    ignored = set(ignored_paths(on))
    images_ignored = set(ignored_paths(images_on))
    if not images_ignored:
        errors.append("build-images.yml has no push paths-ignore list")
    if extra := sorted(ignored - images_ignored):
        errors.append(f"the push trigger ignores {extra}, which build-images.yml builds on")
    if missing := sorted(images_ignored - ignored - PUSH_ONLY_IMAGES_IGNORES):
        errors.append(f"the push trigger must ignore {missing}, as build-images.yml does")
    if ".github/workflows/forky-publish.yml" in ignored:
        errors.append("the push trigger must not ignore forky-publish.yml: a repair of it must publish")
    schedule = code(block(on, on.index("  schedule:"), 2)) if "  schedule:" in on else []
    if len(schedule) != 1 or not re.match(r'^    - cron: "\d{1,2} \d{1,2} \* \* \*"$', schedule[0]):
        errors.append(f"the schedule must be exactly 1 daily cron; found {schedule}")
    return errors


def check_concurrency(lines: list[str]) -> list[str]:
    errors: list[str] = []
    if (found := [line for line in code(top_block(lines, "concurrency") or []) if line.strip()]) != RUN_CONCURRENCY:
        errors.append(
            "automatic runs must take turns and never replace each other (ADR-0050):\n"
            f"  expected {RUN_CONCURRENCY}\n  actual   {found}"
        )
    for name, group in ((JOB, PUBLISH_GROUP), (PROMOTE_JOB, PROMOTE_GROUP)):
        job = job_block(lines, name) or []
        found = code(block(job, job.index("    concurrency:"), 4)) if "    concurrency:" in job else []
        if found != [group, QUEUE, NO_CANCEL]:
            errors.append(
                f"{name} must hold exactly the concurrency group of its product (ADR-0050, ADR-0051):\n"
                f"  expected {[group, QUEUE, NO_CANCEL]}\n  actual   {found}"
            )
    return errors


def check_independence(job: list[str]) -> list[str]:
    """A failed or hung product stops nothing else (ADR-0050)."""
    errors: list[str] = []
    strategy = code(block(job, job.index("    strategy:"), 4)) if "    strategy:" in job else []
    if strategy[:3] != STRATEGY:
        errors.append(
            f"{JOB} must set fail-fast: false, or 1 failed product cancels the others between push and signature, "
            "and max-parallel: 2, which leaves runners for trixie"
        )
    if JOB_TIMEOUT not in job:
        errors.append(f"{JOB} must set {JOB_TIMEOUT.strip()}")
    by_name = dict(steps(job))
    for name in ("Build Image", "Package image"):
        if STEP_TIMEOUT not in by_name.get(name, []):
            errors.append(f"step {name!r} must set {STEP_TIMEOUT.strip()}, so that a hang ends before the push")
    return errors


def check_nightly(text: str) -> list[str]:
    lines = text.splitlines()
    found = "\n".join(["  forky-freshness:"] + code(job_block(lines, "forky-freshness") or [])).rstrip() + "\n"
    found = re.sub(r"@[0-9a-f]{40} # v\S+", "@SHA", found)
    errors = []
    if found != FRESHNESS_JOB:
        errors.append(f"nightly-compliance.yml must hold this job:\n{FRESHNESS_JOB}  actual:\n{found}")
    if not any(re.match(r'^    - cron: "\d{1,2} \d{1,2} \* \* \*"$', line) for line in top_block(lines, "on") or []):
        errors.append("nightly-compliance.yml must run every day")
    return errors


def step_script(lines: list[str], name: str, job: str = SELECT_JOB) -> str:
    step = dict(steps(job_block(lines, job) or [])).get(name, [])
    if "        run: |" not in step:
        return ""
    return "\n".join(line[10:] for line in block(step, step.index("        run: |"), 8))


def select_script(lines: list[str]) -> str:
    return step_script(lines, SELECT_STEP)


def run_select(
    script: str, event: str, profile: str = "", promote: str = "", source_tag: str = "", current: str = "true"
) -> list[str] | None:
    """The products that the select script puts in the matrix; None if it fails."""
    with tempfile.TemporaryDirectory() as tmp:
        output = Path(tmp) / "output"
        output.touch()
        result = subprocess.run(
            ["bash", "-c", script],
            env={
                **os.environ, "GITHUB_OUTPUT": str(output),
                "GITHUB_STEP_SUMMARY": str(Path(tmp) / "summary"),
                "EVENT_NAME": event, "PROFILE": profile, "PROMOTE": promote, "SOURCE_TAG": source_tag,
                "CURRENT": current,
            },
            capture_output=True, text=True, check=False,
        )
        matrix = [l.removeprefix("matrix=") for l in output.read_text().splitlines() if l.startswith("matrix=")]
    if result.returncode != 0:
        return None if not matrix else ["failed after it wrote a matrix"]
    return [entry["profile"] for entry in json.loads(matrix[0])] if len(matrix) == 1 else []


# `gh api URL --jq FILTER` from recorded answers; an unknown URL fails.
GH_STUB = r"""#!/bin/bash
args=("$@")
[[ ${args[1]} != --paginate ]] || args=("${args[0]}" "${args[@]:2}")
[[ ${#args[@]} -eq 4 && ${args[0]} == api && ${args[2]} == --jq ]] || { echo "gh stub: $*" >&2; exit 64; }
url=${args[1]#repos/frostyard/snosi/}
jq -r --arg url "${url#actions/}" "if has(\$url) then .[\$url] else error(\"HTTP 500 \" + \$url) end | ${args[3]}" "$GH_ANSWERS"
"""


# The log of a job from recorded answers; an unknown URL fails.
CURL_STUB = r"""#!/bin/bash
url=${*: -1}
[[ $* == "-fsSL --retry 3 -H @- "* && $(cat) == "Authorization: Bearer token" ]] || { echo "curl stub: $*" >&2; exit 64; }
jq -er --arg url "${url#https://api.github.com/repos/frostyard/snosi/actions/}" '.[$url] // error("HTTP 500 " + $url)' "$GH_ANSWERS"
"""


def run_with_gh(script: str, answers: dict, env: dict | None = None) -> tuple[int, str]:
    """Run a bash script with recorded GitHub answers: status and all output."""
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for name, stub in (("gh", GH_STUB), ("curl", CURL_STUB)):
            (root / name).write_text(stub)
            (root / name).chmod(0o755)
        (root / "answers").write_text(json.dumps(answers))
        for name in ("output", "summary"):
            (root / name).touch()
        result = subprocess.run(
            ["bash", "-c", script],
            env={
                **os.environ, "PATH": f"{root}:{os.environ['PATH']}", "GH_ANSWERS": str(root / "answers"), "GH_TOKEN": "token",
                "GITHUB_OUTPUT": str(root / "output"),
                "GITHUB_STEP_SUMMARY": str(root / "summary"), "GITHUB_REPOSITORY": "frostyard/snosi", **(env or {}),
            },
            capture_output=True, text=True, check=False,
        )
        text = result.stdout + result.stderr + (root / "output").read_text() + (root / "summary").read_text()
        return result.returncode, text


MAIN_URL = "git/ref/heads/main"
MINE, NEWER = "a" * 40, "b" * 40


def head_errors(script: str) -> list[str]:
    """A step that reads the head of main, for a run of commit MINE."""
    cases = [
        ("this commit is the head of main", {MAIN_URL: {"object": {"sha": MINE}}}, "true"),
        ("main has moved on, or an old commit is run again", {MAIN_URL: {"object": {"sha": NEWER}}}, "false"),
        ("GitHub does not answer", {}, None),
        ("GitHub answers without a commit", {MAIN_URL: {"object": {}}}, None),
    ]
    errors = []
    for name, answers, expected in cases:
        status, text = run_with_gh(script, answers, {"GITHUB_SHA": MINE})
        found = re.findall(r"^current=(.*)$", text, re.M)
        if (status == 0) != (expected is not None) or found != ([expected] if expected else []):
            errors.append(f"the head of main: {name}: must give {expected}; status {status}: {text}")
    return errors


def freshness_errors(script: str) -> list[str]:
    now = datetime.datetime.now(datetime.timezone.utc)

    def ago(**delta: int) -> str:
        return (now - datetime.timedelta(**delta)).strftime("%Y-%m-%dT%H:%M:%SZ")

    def page(number: int) -> str:
        return f"workflows/forky-publish.yml/runs?per_page=100&page={number}"

    answers: dict = {}

    def run(ident: int, products: list[str], done: str, created: str = "", branch: str = "main", back: bool = False,
            conclusion: str = "success", updated: str = "", held: str = "skipped") -> dict:
        move = {"name": MOVE_STEP if back else FORKY_STEP, "conclusion": conclusion, "completed_at": done}
        push = {"name": "Push immutable version tag", "conclusion": "success", "completed_at": done}
        hold = {"name": HELD_STEP, "conclusion": held, "completed_at": done}
        answers[f"runs/{ident}/jobs?filter=all&per_page=100"] = {"jobs": [
            {"name": "select", "id": ident, "steps": [{"name": SELECT_STEP, "conclusion": "success", "completed_at": done}]},
            {"name": JOB, "steps": []},
            *({"name": f"{PROMOTE_JOB} ({p})" if back else f"{JOB} ({p}, Some Image)", "id": ident, "steps": [push, move, hold]} for p in products),
        ]}
        return {"id": ident, "head_branch": branch, "created_at": created or done, "updated_at": updated or done}

    def old_promotion(ident: int, product: str, done: str, previous: str = "sha256:old", log: bool = True) -> dict:
        """A run from before ADR-0051: the job name has no product, its log has."""
        move = {"name": MOVE_STEP, "conclusion": "success", "completed_at": done}
        answers[f"runs/{ident}/jobs?filter=all&per_page=100"] = {"jobs": [{"id": ident, "name": PROMOTE_JOB, "steps": [move]}]}
        env = {"IMAGE": f"ghcr.io/frostyard/{product}", "PREVIOUS": previous, "DIGEST": "sha256:new"}
        if log:
            answers[f"jobs/{ident}/logs"] = "\n".join(
                [f"{done} \x1b[36;1m  echo \"$IMAGE $PREVIOUS\"\x1b[0m", *(f"{done}   {key}: {value}" for key, value in env.items()), f"{done} ##[endgroup]"])
        return {"id": ident, "head_branch": "main", "created_at": done, "updated_at": done}

    hour, old = ago(hours=1), ago(days=4)
    cases = [
        ("1 run moved all 4", [[run(1, PRODUCTS, hour)]], []),
        ("a rerun of an old run moved them today", [[run(2, PRODUCTS, hour, created=ago(days=20))]], []),
        ("the move is on the second page", [
            [run(n, [], hour) for n in range(100, 110)], [run(3, PRODUCTS, ago(days=2))]], []),
        ("a run that failed for 1 product and a later one of it", [
            [run(4, ["sundog"], hour), run(5, ["floe", "snow", "snowfield"], ago(hours=9))]], []),
        ("3 products moved and 1 was moved back to an old image today", [
            [run(6, ["snow"], hour, back=True), run(7, ["floe", "snowfield", "sundog"], hour)]], []),
        ("1 product is missing", [[run(8, ["floe", "snow", "snowfield"], hour)], []], ["sundog"]),
        ("published, but main moved on before the move", [[run(9, PRODUCTS, hour, conclusion="skipped")], []], PRODUCTS),
        ("dispatches to the image that the tag already has", [
            [run(20, PRODUCTS, hour, back=True, conclusion="skipped")], []], PRODUCTS),
        ("a promotion from before ADR-0051", [[old_promotion(40, "snow", hour)], []], ["floe", "snowfield", "sundog"]),
        ("one of them to the image that the tag already had", [[old_promotion(41, "snow", hour, "sha256:new")], []], PRODUCTS),
        ("one of them 4 days ago, whose log is not read", [[old_promotion(42, "snow", old, log=False) | {"updated_at": hour}], []], PRODUCTS),
        ("published, but the move failed", [[run(10, PRODUCTS, hour, conclusion="failure")], []], PRODUCTS),
        ("main moved on before each build", [[run(11, [], hour)], []], PRODUCTS),
        ("another branch", [[run(12, PRODUCTS, hour, branch="test")], []], PRODUCTS),
        ("moved 4 days ago", [[run(13, PRODUCTS, old)], []], PRODUCTS),
        ("moved 4 days ago in a run that changed today", [[run(14, PRODUCTS, old, updated=hour)], []], PRODUCTS),
        ("no run at all", [[]], PRODUCTS),
        ("the search ends at runs that nobody can rerun", [[run(15, PRODUCTS, ago(days=40))]], PRODUCTS),
    ]
    errors = []
    for name, pages, missing in cases:
        served = {**answers, **{page(n): {"workflow_runs": runs} for n, runs in enumerate(pages, 1)}}
        status, text = run_with_gh(script, served)
        found = [
            p for p in PRODUCTS
            if re.search(rf"::error::{p}:forky has not moved for 3 days .*: see the forky-publish.yml runs\n", text)
        ]
        if found != missing or (status != 0) != bool(missing) or "HTTP 500" in text:
            errors.append(f"{FRESHNESS.name}: {name}: must report {missing}; status {status}: {text}")
    for name, done, reason in (("a hold", hour, f"held by FORKY_HOLD at {hour}"), ("a hold 4 days ago", old, "see the forky-publish.yml runs")):
        runs = [run(30, PRODUCTS, done, conclusion="skipped", held="success"), run(31, ["snow"], hour)]
        status, text = run_with_gh(script, {**answers, page(1): {"workflow_runs": runs}, page(2): {"workflow_runs": []}})
        if status == 0 or text.count(f": {reason}\n") != 3 or "snow:forky has not" in text:
            errors.append(f"{FRESHNESS.name}: {name} must say {reason!r} of all but snow; status {status}: {text}")
    unread = [old_promotion(43, "snow", hour, log=False)]
    status, text = run_with_gh(script, {**answers, page(1): {"workflow_runs": unread}, page(2): {"workflow_runs": []}})
    if status == 0 or "HTTP 500" not in text:
        errors.append(f"{FRESHNESS.name}: an unreadable log must fail; status {status}: {text}")
    status, text = run_with_gh(script, {})
    if status == 0 or "HTTP 500" not in text:
        errors.append(f"{FRESHNESS.name}: an API error must fail; status {status}: {text}")
    return errors


def record_errors(script: str) -> list[str]:
    """The run summary says what was published and what happened to :forky."""
    cases = [
        ("true", "success", "skipped", "- Moved `i:forky` to this digest"),
        ("true", "skipped", "success", "`i:forky` did not move: held by FORKY_HOLD"),
        ("true", "skipped", "skipped", "`i:forky` did not move: main moved on after the push"),
        ("false", "skipped", "skipped", "- Not published: main moved on"),
        ("", "skipped", "skipped", "- Not published: main moved on"),
    ]
    errors = []
    for current, moved, held, expected in cases:
        env = {"IMAGE": "i", "TAG": "t", "DIGEST": "d", "CURRENT": current, "MOVED": moved, "HELD": held}
        status, text = run_with_gh(script, {}, env)
        published = current == "true"
        if status != 0 or expected not in text or (text.count("i:forky`"), "Digest" in text) != (int(published), published):
            errors.append(f"{SUMMARY_STEP}: {env} must say {expected!r}; status {status}: {text}")
    return errors


def promote_record_errors(script: str) -> list[str]:
    errors = []
    for previous, expected in (("old", "- Moved `i:forky`: `old` -> `d`"), ("none", "- Moved `i:forky`: `none` -> `d`"), ("d", "`i:forky` did not move: it already has `d`")):
        status, text = run_with_gh(script, {}, {"IMAGE": "i", "DIGEST": "d", "PREVIOUS": previous})
        if status != 0 or expected not in text or text.count("i:forky") != 1:
            errors.append(f"{RECORD_STEP}: previous {previous!r} must say {expected!r}; status {status}: {text}")
    return errors


def select_run_errors(script: str) -> list[str]:
    tag = "forky-20260101000000"
    cases = [
        (("push",), PRODUCTS),
        (("schedule",), PRODUCTS),
        (("push", "", "", "", "false"), []),
        (("schedule", "", "", "", "false"), []),
        (("workflow_dispatch", "snow", "false", "", "false"), []),
        (("workflow_dispatch", "snow", "false", "", ""), []),
        *((("workflow_dispatch", product, "false"), [product]) for product in PRODUCTS),
        (("workflow_dispatch", "snow", "true", tag, ""), ["snow"]),
        (("workflow_dispatch", "snow", "false", tag), None),
        (("workflow_dispatch", "cayo", "false"), None),
        (("workflow_dispatch", "", "false"), None),
    ]
    return [
        f"select with {args} must give {expected}; found {found}"
        for args, expected in cases
        if (found := run_select(script, *args)) != expected
    ]


def gate_errors(job: list[str], name: str, event_gate: str) -> list[str]:
    errors: list[str] = []
    condition: list[str] = []
    for index, line in enumerate(job):
        if line.startswith("    if:"):
            condition = [line] + block(job, index, 4)
            break
    condition_text = " ".join(part.strip() for part in condition)
    if "github.ref == 'refs/heads/main'" not in condition_text:
        errors.append(f"{name} job if must require github.ref == 'refs/heads/main'")
    if event_gate not in condition_text:
        errors.append(f"{name} job if must require {event_gate}")
    if "||" in condition_text:
        errors.append(f"{name} job if must not hold an alternative (||)")
    return errors


def secure_build_matrix(images_job: list[str]) -> list[tuple[str, str]]:
    entries: list[tuple[str, str]] = []
    for index, line in enumerate(images_job):
        match = re.match(r"^          - profile: (\S+)\s*$", line)
        if match:
            following = images_job[index + 1] if index + 1 < len(images_job) else ""
            described = re.match(r'^            description: "([^"]*)"\s*$', following)
            entries.append((match.group(1), described.group(1) if described else ""))
    return entries


def head_step_errors(job: list[str], name: str, keys: list[str]) -> list[str]:
    """The step is exactly the script that the self-test runs, on every event."""
    found = [line for line in code(dict(steps(job)).get(name, [])) if line.strip()][1:]
    if found != keys + HEAD_STEP_CODE:
        return [f"{name!r} must be exactly:\n  expected {keys + HEAD_STEP_CODE}\n  actual   {found}"]
    return []


def check_select(lines: list[str], on: list[str], images_job: list[str] | None) -> list[str]:
    errors: list[str] = []
    # The choice input: required, default floe, exactly the 4 products.
    try:
        start = on.index("    inputs:")
    except ValueError:
        return ["workflow_dispatch must declare inputs"]
    inputs = block(on, start, 4)
    names = [m.group(1) for line in inputs if (m := re.match(r"^      ([A-Za-z_-]+):\s*$", line))]
    if names != ["profile", "promote", "source_tag"]:
        errors.append(f"workflow_dispatch must have exactly the inputs profile, promote and source_tag; found {names}")
    promote = block(inputs, inputs.index("      promote:"), 6) if "      promote:" in inputs else []
    for required in ("        type: boolean", "        default: false"):
        if required not in promote:
            errors.append(f"the promote input must set {required.strip()!r}")
    source_tag = block(inputs, inputs.index("      source_tag:"), 6) if "      source_tag:" in inputs else []
    for required in ("        type: string", '        default: ""'):
        if required not in source_tag:
            errors.append(f"the source_tag input must set {required.strip()!r}")
    profile = block(inputs, inputs.index("      profile:"), 6) if "      profile:" in inputs else []
    for required in ("        required: true", "        type: choice", "        default: floe"):
        if required not in profile:
            errors.append(f"the profile input must set {required.strip()!r}")
    options = []
    if "        options:" in profile:
        options = [line.strip().removeprefix("- ").strip() for line in block(profile, profile.index("        options:"), 8) if line.strip()]
    if options != PRODUCTS:
        errors.append(f"the profile input options must be exactly {PRODUCTS}; found {options}")

    select = job_block(lines, SELECT_JOB)
    if select is None:
        return errors + [f"workflow has no {SELECT_JOB} job"]
    errors += gate_errors(select, SELECT_JOB, PUBLISH_GATE)
    permissions = block(select, select.index("    permissions:"), 4) if "    permissions:" in select else []
    if permissions != SELECT_PERMISSIONS:
        errors.append(f"{SELECT_JOB} job permissions must be exactly {SELECT_PERMISSIONS}; found {permissions}")
    if (names := [name for name, _ in steps(select)]) != [SELECT_HEAD_STEP, SELECT_STEP]:
        errors.append(f"{SELECT_JOB} steps must be exactly {[SELECT_HEAD_STEP, SELECT_STEP]}; found {names}")
    errors += head_step_errors(select, SELECT_HEAD_STEP, SELECT_HEAD_KEYS)
    if "environment:" in "\n".join(select):
        errors.append(f"{SELECT_JOB} job must not use an environment")
    select_code = code(select)
    if any(line.strip().startswith("uses:") for line in select_code):
        errors.append(f"{SELECT_JOB} job must run no action (no checkout)")
    if any("secrets." in line for line in select_code):
        errors.append(f"{SELECT_JOB} job must use no secret")
    if "      matrix: ${{ steps.select.outputs.matrix }}" not in select:
        errors.append(f"{SELECT_JOB} job must output matrix from its select step")
    table = [(m.group(1), m.group(2)) for line in select_code if (m := TABLE_ROW.match(line))]
    if images_job is not None:
        expected = secure_build_matrix(images_job)
        if table != expected:
            errors.append(f"the {SELECT_JOB} table must equal the secure-build matrix {expected}; found {table}")
    if not any(SELECT_FALLBACK.match(line) for line in select_code):
        errors.append(f"the {SELECT_JOB} table must fail (exit 1) on any other value")
    if not any(line.strip() == SELECT_JSON for line in select_code):
        errors.append(f"the {SELECT_JOB} step must add 1 matrix entry per product: {SELECT_JSON}")
    if sum("matrix=" in line and "GITHUB_OUTPUT" in line for line in select_code) != 1:
        errors.append(f"the {SELECT_JOB} step must write the matrix output exactly once")

    # A source_tag without promote fails before any job that writes.
    select_commands = commands(select)
    refusal = [i for i, c in enumerate(select_commands) if c == SOURCE_TAG_REFUSAL]
    if not refusal or "exit 1" not in select_commands[refusal[0] + 1 : refusal[0] + 4]:
        errors.append(f"the {SELECT_JOB} step must refuse a source_tag without promote: {SOURCE_TAG_REFUSAL} ... exit 1")
    errors += run_expression_errors(select, SELECT_JOB)

    # The inputs reach a script only through env, and the job conditions.
    for line in code(lines):
        if "inputs." in line and line not in INPUT_LINES:
            errors.append(f"inputs may only reach a step through env or a job condition; found {line.strip()}")
    for line, count in INPUT_LINES.items():
        if sum(entry == line for entry in code(lines)) != count:
            errors.append(f"the line {line.strip()!r} must appear exactly {count} time(s)")
    for line in (SELECT_EVENT_ENV, SELECT_ENV, PROMOTE_ENV, SOURCE_TAG_ENV, CURRENT_ENV):
        if sum(entry == line for entry in select_code) != 1:
            errors.append(f"the {SELECT_JOB} step must take the value once through env: {line.strip()}")
    return errors


def run_expression_errors(job: list[str], name: str) -> list[str]:
    """No ${{ }} expression inside a run: script of the job."""
    errors: list[str] = []
    for index, line in enumerate(job):
        if re.match(r"^\s+run: ", line) or re.match(r"^\s+run:\s*$", line):
            indent = len(line) - len(line.lstrip(" "))
            script = [line] + block(job, index, indent)
            for entry in script:
                if "${{" in entry:
                    errors.append(f"{name}: a run: script must take values only through env; found {entry.strip()}")
    return errors


def condition_terms(job: list[str]) -> list[str]:
    for index, line in enumerate(job):
        if line.startswith("    if:"):
            text = " ".join(part.strip() for part in [line] + block(job, index, 4))
            return [term.strip() for term in text.removeprefix("if:").replace(">-", "").split("&&")]
    return []


def ncommands(lines: list[str]) -> list[str]:
    """commands() with each run of whitespace folded to 1 space."""
    return [" ".join(c.split()) for c in commands(lines)]


def step_index(job_steps: list[tuple[str, list[str]]], needle: str) -> list[int]:
    return [i for i, (_, step) in enumerate(job_steps) if any(needle in c for c in ncommands(step))]


def check_promote(lines: list[str], publish: list[str] | None) -> list[str]:
    errors: list[str] = []
    job = job_block(lines, PROMOTE_JOB)
    if job is None:
        return [f"workflow has no {PROMOTE_JOB} job"]
    errors += gate_errors(job, PROMOTE_JOB, PROMOTE_GATE)
    if "inputs.promote" not in condition_terms(job):
        errors.append(f"{PROMOTE_JOB} job if must require inputs.promote")
    if "    needs: select" not in job:
        errors.append(f"{PROMOTE_JOB} job must declare needs: select")
    if PROMOTE_NAME not in job:
        errors.append(f"{PROMOTE_JOB} must be named for its product, which 2 scripts read: {PROMOTE_NAME.strip()}")
    if "    environment: native-build" not in job:
        errors.append(f"{PROMOTE_JOB} job must run in environment native-build")
    try:
        permissions = block(job, job.index("    permissions:"), 4)
    except ValueError:
        permissions = []
    if [line for line in permissions if line.strip()] != ["      contents: read", "      packages: write"]:
        errors.append(f"{PROMOTE_JOB} permissions must be exactly contents: read and packages: write; found {permissions}")
    job_code = code(job)
    for word in ("id-token", "attestations", "secrets.SIGNING_SECRET"):
        if any(word in line for line in job_code):
            errors.append(f"{PROMOTE_JOB} job must not use {word}")
    job_env: list[str] = []
    if "    env:" in job:
        job_env = block(job, job.index("    env:"), 4)
    if "      SNOSI_BOOTC_SECURE_SUITE: forky" not in job_env:
        errors.append(f"{PROMOTE_JOB} job env must set SNOSI_BOOTC_SECURE_SUITE: forky")
    errors += run_expression_errors(job, PROMOTE_JOB)

    promote_steps = steps(job)
    names = [name for name, _ in promote_steps]
    if names != PROMOTE_STEPS:
        errors.append(f"{PROMOTE_JOB} steps must be exactly {PROMOTE_STEPS}; found {names}")
    by_name = dict(promote_steps)

    checkout = by_name.get("Checkout repository", [])
    if not any(line.strip().startswith("uses: actions/checkout@") for line in checkout) or \
            "          persist-credentials: false" not in checkout:
        errors.append(f"{PROMOTE_JOB} must check out with persist-credentials: false")
    publish_steps = dict(steps(publish or []))
    for name in ("Log in to ghcr.io", "Install Cosign"):
        promote_uses = [l.strip() for l in code(by_name.get(name, [])) if l.strip().startswith(("uses:", "cosign-release:"))]
        publish_uses = [l.strip() for l in code(publish_steps.get(name, [])) if l.strip().startswith(("uses:", "cosign-release:"))]
        if not promote_uses or promote_uses != publish_uses:
            errors.append(f"{PROMOTE_JOB} step {name!r} must use {publish_uses}, as {JOB}; found {promote_uses}")

    # The source tag: only forky-<14 digits>.
    source = by_name.get(SOURCE_STEP, [])
    source_commands = ncommands(source)
    if SOURCE_TAG_ENV not in source:
        errors.append(f"{SOURCE_STEP} must take source_tag through env: {SOURCE_TAG_ENV.strip()}")
    if SOURCE_PATTERN not in source_commands or SOURCE_MATCH not in source_commands or \
            "exit 1" not in source_commands[source_commands.index(SOURCE_MATCH) + 1 :][:3]:
        errors.append(f"{SOURCE_STEP} must fail unless source_tag matches {SOURCE_PATTERN}")
    if 'echo "version=${SOURCE_TAG#forky-}" >> "$GITHUB_OUTPUT"' not in source_commands:
        errors.append(f"{SOURCE_STEP} must output the 14 digits of the source tag as version")

    # The plan, then the signature, then the version, then the move.
    resolve_commands = ncommands(by_name.get(RESOLVE_STEP, []))
    for needle in ('"docker://$IMAGE:$SOURCE_TAG")', '"docker://$IMAGE:forky" 2>"$err"); then', "previous=none"):
        if not any(needle in c for c in resolve_commands):
            errors.append(f"{RESOLVE_STEP} must hold {needle!r}")
    for line in PLAN_LINES:
        if line not in resolve_commands:
            errors.append(f"{RESOLVE_STEP} must write {line!r} to the step summary")
    if '} >> "$GITHUB_STEP_SUMMARY"' not in resolve_commands:
        errors.append(f"{RESOLVE_STEP} must write the plan to the step summary")
    for name, command, env in (
        (VERIFY_STEP, VERIFY_COMMAND, [RESOLVED_DIGEST]),
        (VERSION_STEP, VERSION_COMMAND, [RESOLVED_DIGEST, SOURCE_VERSION]),
        (MOVE_STEP, MOVE_COMMAND, [RESOLVED_DIGEST]),
    ):
        step = by_name.get(name, [])
        gates = [line for line in step if re.match(r"^        ['\"]?(?:if|continue-on-error)['\"]?\s*:", line)]
        if gates != ([IF_MOVES] if name == MOVE_STEP else []):
            errors.append(f"{name} must be skipped only when nothing moves; found {gates}")
        if command not in ncommands(step):
            errors.append(f"{name} must run {command}")
        for line in env:
            if line not in step:
                errors.append(f"{name} must set {line.strip()}")
    plan_at = [i for i, (_, step) in enumerate(promote_steps) if PLAN_LINES[3] in ncommands(step)]
    verify_at = step_index(promote_steps, "cosign verify")
    version_at = step_index(promote_steps, "check-image-version.sh")
    move_at = step_index(promote_steps, "promote-forky-image.sh")
    order = [plan_at, verify_at, version_at, move_at]
    if any(len(found) != 1 for found in order) or [f[0] for f in order] != sorted(f[0] for f in order):
        errors.append(
            f"{PROMOTE_JOB} must record the plan, verify the signature, check the version and move :forky, "
            f"once each and in this order; found steps {order}"
        )

    # The move is the only registry write, so nothing writes after it.
    writers = [name for name, step in promote_steps if any(w in c for c in ncommands(step) for w in REGISTRY_WRITES)]
    if writers != [MOVE_STEP]:
        errors.append(f"{MOVE_STEP} must be the only registry-writing step of {PROMOTE_JOB}; found {writers}")

    # Never latest, in any step.
    for name, step in promote_steps:
        for line in code(step):
            if re.search(r"\blatest\b", line):
                errors.append(f"{PROMOTE_JOB} step {name!r} must not name latest: {line.strip()}")
    return errors


def latest_promotion_errors(
    images_steps: list[tuple[str, list[str]]], move: str = LATEST_STEP, where: str = "build-images.yml secure-build"
) -> list[str]:
    # ADR-0045: only promote after the immutable digest and its attachments
    # have passed every check. Keep Actions' default success() gate: a custom
    # `if` can skip a required check or run the promotion despite a failure.
    required = [
        "Push immutable version tag",
        "Sign immutable image digest",
        "Verify pushed secure image",
        "Validate policy-copied secure artifact",
        "Check core Flatpak label on pushed digest",
        "Check image version annotation on pushed digest",
        "Upload SBOM",
        "Sign SBOM",
        "Attest build provenance",
        "Re-verify key signature after attestation",
        move,
    ]
    if [name for name, _ in images_steps if name in required] != required:
        return [f"{where} must run push, signing, validation and attestation before {move!r}, in order"]
    names = [name for name, _ in images_steps]
    return [
        f"{where} {name!r} must use the default success gate, found {line.strip()!r}"
        for name, step in images_steps[names.index(required[0]) : names.index(move) + 1]
        for line in step
        if re.match(r"^        ['\"]?(?:if|continue-on-error)['\"]?\s*:", line)
        and move == LATEST_STEP
    ]


def unguard(name: str, step: list[str], images_step: list[str], guard: str) -> list[str]:
    """Require guard on the step, beside the condition that the step has in
    secure-build, then take it off for the comparison with that step. A step
    that always runs there always runs here."""
    # Only the first two Syft downloads may fail without stopping the job.
    soft_fail = re.compile(r"^        ['\"]?continue-on-error['\"]?\s*:")
    wanted_soft_fail = (
        ["        continue-on-error: true"]
        if name in {"Download Syft (attempt 1)", "Download Syft (attempt 2)"} else []
    )
    if any([line for line in s if soft_fail.match(line)] != wanted_soft_fail for s in (step, images_step)):
        return [f"step {name!r} has unexpected continue-on-error settings"]

    condition = re.compile(r"^        ['\"]?if['\"]?\s*:")
    own = [line for line in images_step if condition.match(line)]
    if own == ["        if: always()"]:
        wanted = own
    elif own:
        wanted = [f"{guard} && ({own[0].removeprefix('        if: ')})"]
    else:
        wanted = [guard]
    if [line for line in step if condition.match(line)] != wanted:
        return [f"step {name!r} must have only the condition {wanted[0].strip()!r}"]
    step[:] = [restored for line in step for restored in (own if line == wanted[0] else [line])]
    return []


def check(forky_text: str, images_text: str) -> list[str]:
    errors: list[str] = []
    lines = forky_text.splitlines()

    # 1. Triggers, permissions, job gate, environment, suite.
    on = top_block(lines, "on")
    if on is None:
        errors.append("workflow has no top-level on: block")
    else:
        errors += check_triggers(on, top_block(images_text.splitlines(), "on") or [])
        errors += check_select(lines, on, job_block(images_text.splitlines(), "secure-build"))
    if "permissions: {}" not in lines:
        errors.append("top-level permissions must be {}")

    # 6. The concurrency groups: no cancel, and nothing replaced in a queue.
    errors += check_concurrency(lines)

    jobs = top_block(lines, "jobs") or []
    names = [m.group(1) for line in jobs if (m := JOB_KEY.match(line))]
    if names != [SELECT_JOB, JOB, PROMOTE_JOB]:
        errors.append(f"the workflow must hold exactly the jobs {[SELECT_JOB, JOB, PROMOTE_JOB]}; found {names}")
    job = job_block(lines, JOB)
    if job is None:
        errors.append(f"workflow has no {JOB} job")
        return errors

    errors += gate_errors(job, JOB, PUBLISH_GATE)
    if "!inputs.promote" not in condition_terms(job):
        errors.append(f"{JOB} job if must require !inputs.promote, so promote=true builds nothing")
    if SELECTED not in condition_terms(job):
        errors.append(f"{JOB} job if must require {SELECTED}, so a run that main has moved on from builds nothing")
    errors += check_independence(job)
    permissions = block(job, job.index("    permissions:"), 4) if "    permissions:" in job else []
    if permissions != PUBLISH_PERMISSIONS:
        errors.append(f"{JOB} permissions must be exactly {PUBLISH_PERMISSIONS}; found {permissions}")
    errors += check_promote(lines, job)
    if "    needs: select" not in job:
        errors.append(f"{JOB} job must declare needs: select")
    if MATRIX_INCLUDE not in job or any(re.match(r"^\s+- profile:", line) for line in job):
        errors.append(f"{JOB} matrix must be only {MATRIX_INCLUDE.strip()}")
    if "    environment: native-build" not in job:
        errors.append("job must run in environment native-build")

    job_env: list[str] = []
    for index, line in enumerate(job):
        if line == "    env:":
            job_env = block(job, index, 4)
            break
    if "      SNOSI_BOOTC_SECURE_SUITE: forky" not in job_env:
        errors.append("job env must set SNOSI_BOOTC_SECURE_SUITE: forky")

    forky_steps = steps(job)
    by_name = dict(forky_steps)

    # 2. Never latest, R2, release or artifact upload.
    job_code = code(job)
    for text in FORBIDDEN_TEXT:
        if any(text in line for line in job_code):
            errors.append(f"no step may use {text}")
    for name, step in forky_steps:
        for line in code(step):
            if ":latest" in line:
                errors.append(f"step {name!r} names a :latest reference: {line.strip()}")

    # 3. Forky build, forky tag, 14-digit IMAGE_VERSION, suite under sudo.
    version_step = by_name.get("Generate version tag", [])
    version_code = "\n".join(code(version_step))
    if 'echo "tag=forky-$version"' not in version_code or 'echo "version=$version"' not in version_code:
        errors.append("version step must output version=<timestamp> and tag=forky-<timestamp>")
    if "version=$(date +%Y%m%d%H%M%S)" not in version_code:
        errors.append("version step must derive a 14-digit timestamp")

    build = commands(by_name.get("Build Image", []))
    if not any("mkosi --release forky " in c and f'--image-version "{VERSION}"' in c for c in build):
        errors.append(f'Build Image must run mkosi --release forky with --image-version "{VERSION}"')

    package = commands(by_name.get("Package image", []))
    package_call = [c for c in package if "buildah-package.sh" in c]
    if len(package_call) != 1:
        errors.append("Package image must call buildah-package.sh exactly once")
    else:
        call = package_call[0]
        if f'"$IMAGE:{TAG}"' not in call:
            errors.append("Package image must package $IMAGE:<forky tag>")
        if f'"org.opencontainers.image.version={VERSION}"' not in call:
            errors.append("the image version label must be the 14-digit version")
    if any(f"org.opencontainers.image.version={TAG}" in line for line in job):
        errors.append("the image version label must not carry the forky- tag")

    for name in ("Check image version annotation", "Check image version annotation on pushed digest"):
        step_commands = [c for c in commands(by_name.get(name, [])) if "check-image-version.sh" in c]
        if len(step_commands) != 1 or f'"{VERSION}"' not in step_commands[0]:
            errors.append(f"{name} must check the 14-digit version")

    push = [c for c in commands(by_name.get("Push immutable version tag", [])) if "push-immutable-image.sh" in c]
    if len(push) != 1 or not push[0].rstrip(")").endswith(f'"$IMAGE" "{TAG}"'):
        errors.append("Push immutable version tag must push exactly $IMAGE <forky tag>")

    verify = by_name.get("Verify pushed secure image", [])
    if f"          VERSION_TAG: {TAG}" not in verify:
        errors.append("Verify pushed secure image must verify the forky tag")
    for name in ("Verify pushed secure image", "Validate policy-copied secure artifact"):
        if "          LOCAL_REF: localhost/snosi-verified-${{ matrix.profile }}:" + TAG not in by_name.get(name, []):
            errors.append(f"{name} must use the local reference of the forky tag")

    for name, step in forky_steps:
        for command in commands(step):
            if not re.search(r"(^|[\s(])sudo\s", command):
                continue
            for script in SUITE_AWARE:
                if script in command:
                    before = command.split(script, 1)[0]
                    if SUITE_PASS not in before:
                        errors.append(f"step {name!r} runs {script} under sudo without {SUITE_PASS}")

    # 4. Drift guard against build-images.yml secure-build.
    images_job = job_block(images_text.splitlines(), "secure-build")
    if images_job is None:
        errors.append("build-images.yml has no secure-build job")
        return errors
    images_steps = steps(images_job)
    errors += latest_promotion_errors(images_steps)
    # ADR-0051: the same checks, in the same order, gate the move of :forky.
    errors += latest_promotion_errors(forky_steps, FORKY_STEP, JOB)
    # Their conditions are checked below, step by step.
    errors += head_step_errors(job, MOVE_HEAD_STEP, MOVE_HEAD_KEYS)
    for name, expected in ((FORKY_STEP, FORKY_STEP_CODE), (HELD_STEP, HELD_STEP_CODE)):
        if (found := [line for line in code(by_name.get(name, [])) if line.strip()][1:]) != expected:
            errors.append(f"{name!r} must be exactly:\n  expected {expected}\n  actual   {found}")
    movers = [name for name, step in forky_steps if any("promote-forky-image.sh" in line for line in code(step))]
    if movers != [FORKY_STEP]:
        errors.append(f"only {FORKY_STEP!r} may move :forky in {JOB}; found {movers}")
    for omitted in OMITTED_STEPS:
        if omitted not in dict(images_steps):
            errors.append(f"build-images.yml secure-build no longer has the omitted step {omitted!r}; update this test")
    expected = [BUILD_HEAD_STEP] + [
        added
        for name, _ in images_steps
        if name == LATEST_STEP or name not in OMITTED_STEPS
        for added in {
            LATEST_STEP: [MOVE_HEAD_STEP, FORKY_STEP, HELD_STEP],
            FIRST_PACKAGED: [PACKAGE_HEAD_STEP, FIRST_PACKAGED],
            FIRST_CURRENT: [PUSH_HEAD_STEP, FIRST_CURRENT],
        }.get(name, [name])
    ] + [SUMMARY_STEP]
    actual = [name for name, _ in forky_steps]
    if actual != expected:
        errors.append(
            "step names differ from build-images.yml secure-build with the move of :forky for latest, minus the omitted steps, plus the summary step:\n"
            f"  expected {expected}\n  actual   {actual}"
        )
    # ADR-0050: the check directly before the push, and the push and all that
    # needs its digest only when it passed. secure-build has no such condition.
    errors += head_step_errors(job, PUSH_HEAD_STEP, PUSH_HEAD_KEYS)
    if by_name.get(SUMMARY_STEP, [])[2:5] != SUMMARY_ENV:
        errors.append(f"{SUMMARY_STEP!r} must set {[line.strip() for line in SUMMARY_ENV]}")
    current: list[tuple[str, list[str]]] = []
    if FIRST_CURRENT in actual and LAST_CURRENT in actual:
        current = forky_steps[actual.index(FIRST_CURRENT) : actual.index(LAST_CURRENT) + 1]
    for name, step in current:
        if [line for line in step if re.match(r"^        ['\"]?(?:if|continue-on-error)['\"]?\s*:", line)] != [IF_CURRENT]:
            errors.append(f"step {name!r} must have only the condition {IF_CURRENT.strip()!r}")
        step[:] = [line for line in step if line != IF_CURRENT]
    images_by_name = dict(images_steps)
    # ADR-0066: an outdated job skips the build, the keys and the packaging too.
    errors += head_step_errors(job, BUILD_HEAD_STEP, BUILD_HEAD_KEYS)
    errors += head_step_errors(job, PACKAGE_HEAD_STEP, PACKAGE_HEAD_KEYS)
    if actual == expected:
        packaging, push = actual.index(PACKAGE_HEAD_STEP), actual.index(PUSH_HEAD_STEP)
        early = [(IF_BUILDS, item) for item in forky_steps[1:packaging]]
        early += [(IF_PACKAGES, item) for item in forky_steps[packaging + 1 : push]]
        early += [(IF_BUILDS, item) for item in forky_steps if item[0] == CLEANUP_STEP]
        for guard, (name, step) in early:
            errors += unguard(name, step, images_by_name[name], guard)
    for name, step in forky_steps:
        if name in images_by_name:
            forky_uses = [line.strip() for line in step if line.strip().startswith("uses:")]
            images_uses = [line.strip() for line in images_by_name[name] if line.strip().startswith("uses:")]
            if forky_uses != images_uses:
                errors.append(f"step {name!r} uses {forky_uses}, but secure-build uses {images_uses}")
            if name not in VARIED_STEPS:
                forky_body = "\n".join(step).rstrip()
                images_body = "\n".join(images_by_name[name]).rstrip()
                if forky_body != images_body:
                    errors.append(f"step {name!r} differs from secure-build; only {sorted(VARIED_STEPS)} may differ")
    return errors


def _replace_nth(text: str, old: str, new: str, nth: int) -> str:
    """Replace only the nth (1-based) occurrence of old."""
    index = -1
    for _ in range(nth):
        index = text.find(old, index + 1)
        if index < 0:
            raise SystemExit(f"{PREFIX} FAIL self-test anchor is missing: {old!r} #{nth}")
    return text[:index] + new + text[index + len(old):]


def _pin_line(text: str, action: str) -> str:
    """The first `uses: ACTION@SHA # COMMENT` text of the copy (core ADR-0088).

    Self-tests take a pin from the workflow they mutate, never from a SHA
    written here, so their anchors survive a Dependabot bump.
    """
    match = re.search(rf"uses: {re.escape(action)}@[0-9a-f]{{40}}[^\n]*", text)
    if match is None:
        raise SystemExit(f"{PREFIX} FAIL self-test anchor is missing: uses: {action}@<sha>")
    return match.group()


def _job_span(text: str, name: str) -> tuple[int, int]:
    """The character span of the top-level job named `name`."""
    marker = f"\n  {name}:\n"
    if text.count(marker) != 1:
        raise SystemExit(f"{PREFIX} FAIL self-test job is not unique: {name!r}")
    start = text.index(marker) + 1
    match = re.search(r"\n  [A-Za-z0-9_-]+:[ \t]*(?:#.*)?\n", text[start:])
    return start, start + match.start() + 1 if match else len(text)


def _promote_cosign_release(text: str) -> str:
    """The cosign-release line of the promote job's Install Cosign step.

    Taken from the workflow copy, so the self-test anchor survives a pin bump
    (core ADR-0088).
    """
    job = job_block(text.splitlines(), PROMOTE_JOB)
    if job is None:
        raise SystemExit(f"{PREFIX} FAIL self-test anchor is missing: job {PROMOTE_JOB!r}")
    for line in dict(steps(job)).get("Install Cosign", []):
        if line.strip().startswith("cosign-release:"):
            return line
    raise SystemExit(
        f"{PREFIX} FAIL self-test anchor is missing: {PROMOTE_JOB} Install Cosign cosign-release"
    )


def _mutate_promote_cosign_release(text: str) -> str:
    """Point the promote job's cosign at a release other than publish's."""
    line = _promote_cosign_release(text)
    match = re.search(r'cosign-release:\s*"([^"]+)"', line)
    if match is None:
        raise SystemExit(f"{PREFIX} FAIL self-test anchor is missing: {line.strip()!r}")
    mutated_line = line[: match.start(1)] + match.group(1) + "-self-test" + line[match.end(1) :]
    start, end = _job_span(text, PROMOTE_JOB)
    body = text[start:end]
    if body.count(line) != 1:
        raise SystemExit(f"{PREFIX} FAIL self-test anchor is not unique: {line.strip()!r}")
    return text[:start] + body.replace(line, mutated_line, 1) + text[end:]


def _swap_steps(text: str, first: str, second: str) -> str:
    """Swap 2 uniquely named step blocks (not the last step of the file)."""
    def span(name: str) -> tuple[int, int]:
        marker = f"      - name: {name}\n"
        if text.count(marker) != 1:
            raise SystemExit(f"{PREFIX} FAIL self-test anchor is not unique: {marker!r}")
        start = text.index(marker)
        end = text.find("\n      - name: ", start + 1)
        if end < 0:
            raise SystemExit(f"{PREFIX} FAIL self-test step is last: {name!r}")
        return start, end + 1
    (a0, a1), (b0, b1) = sorted([span(first), span(second)])
    return text[:a0] + text[b0:b1] + text[a1:b0] + text[a0:a1] + text[b1:]


def self_test(forky_text: str, images_text: str) -> int:
    def sub(old: str, new: str, count: int = 1):
        def mutate(text: str) -> str:
            if old not in text:
                raise SystemExit(f"{PREFIX} FAIL self-test anchor is missing: {old!r}")
            return text.replace(old, new, count)
        return mutate

    def sub_last(old: str, new: str):
        """Replace the last occurrence: the forky-promote copy of a line."""
        return lambda text: _replace_nth(text, old, new, text.count(old))

    cases = {
        # ADR-0050: the automatic triggers.
        "pull_request trigger": sub("on:\n  push:\n", "on:\n  pull_request:\n  push:\n"),
        "push of any branch": sub("    branches: [main]\n", "    branches: ['**']\n"),
        "push of a tag": sub("    branches: [main]\n", "    branches: [main]\n    tags: ['*']\n"),
        "an image input ignored": sub("    paths-ignore:\n", '    paths-ignore:\n      - "shared/**"\n'),
        "own file ignored": sub("    paths-ignore:\n", '    paths-ignore:\n      - ".github/workflows/forky-publish.yml"\n'),
        "docs not ignored": sub('      - "docs/**"\n', ""),
        "no daily run": sub('    - cron: "30 10 * * *"\n', ""),
        "a weekly run": sub('"30 10 * * *"', '"30 10 * * 1"'),
        "a repository dispatch": sub("  schedule:\n", "  repository_dispatch:\n    types:\n      - build\n  schedule:\n"),
        "a workflow_run trigger": sub("  schedule:\n", "  workflow_run:\n    workflows: [Build Image Variants]\n  schedule:\n"),
        "main gate removed": sub("github.ref == 'refs/heads/main'", "true", 2),
        "publish job main gate removed": lambda t: _replace_nth(t, "github.ref == 'refs/heads/main'", "true", 2),
        "select job main gate removed": lambda t: _replace_nth(t, "github.ref == 'refs/heads/main'", "true", 1),
        "an all option": sub("          - sundog\n", "          - sundog\n          - all\n"),
        "a fifth profile": sub("          - sundog\n", "          - sundog\n          - cayo\n"),
        "a fifth table row": sub(
            '              sundog) description="Sundog Linux OS Image" ;;\n',
            '              sundog) description="Sundog Linux OS Image" ;;\n              cayo) description="Cayo" ;;\n',
        ),
        "a description that differs from secure-build": sub('snow) description="Snow Linux OS Image"', 'snow) description="Snow Image"'),
        "inputs.profile in a run script": sub('products=("$PROFILE")', 'products=("${{ inputs.profile }}")'),
        "inputs.profile in the build": sub("--profile ${{ matrix.profile }}", "--profile ${{ inputs.profile }}"),
        "fallback accepts any value": sub("exit 1 ;;\n            esac", "description=x ;;\n            esac"),
        "an extra matrix entry": sub(SELECT_JSON, "'$matrix + [{profile: \"floe\"}, {profile: $profile, description: $description}]')"),
        "static matrix entry": sub(MATRIX_INCLUDE + "\n", "        include:\n          - profile: floe\n            description: \"Floe Linux Server Image\"\n"),
        "select job with a token that writes": sub("      contents: read\n    outputs:", "      contents: write\n    outputs:"),
        "select job with a checkout": lambda t: sub(
            f"      - name: {SELECT_STEP}\n",
            f"      - name: Checkout\n        {_pin_line(t, 'actions/checkout')}\n      - name: {SELECT_STEP}\n",
        )(t),
        "publish job without needs": sub("    needs: select\n", ""),
        "input not required": sub("        required: true\n", "        required: false\n"),
        "environment removed": sub("    environment: native-build\n", ""),
        "suite env removed": sub("      SNOSI_BOOTC_SECURE_SUITE: forky\n", ""),
        "suite env trixie": sub("      SNOSI_BOOTC_SECURE_SUITE: forky\n", "      SNOSI_BOOTC_SECURE_SUITE: trixie\n"),
        "promote step added": sub(
            "      - name: Install ORAS\n",
            "      - name: Install ORAS\n        run: ./shared/bootc-secure/ci/promote-published-image.sh x y z\n",
        ),
        "latest reference": sub('"docker://$IMAGE@$DIGEST" "', '"docker://$IMAGE:latest" "'),
        "trixie build": sub("mkosi --release forky ", "mkosi "),
        "bare timestamp tag": sub('echo "tag=forky-$version"', 'echo "tag=$version"'),
        "package without suite": sub('            SNOSI_BOOTC_SECURE_SUITE="$SNOSI_BOOTC_SECURE_SUITE" \\\n            ./shared/outformat', "            ./shared/outformat"),
        "push without suite": sub('sudo TMPDIR="$TMPDIR" SNOSI_BOOTC_SECURE_SUITE="$SNOSI_BOOTC_SECURE_SUITE" \\\n', 'sudo TMPDIR="$TMPDIR" \\\n'),
        "artifact without suite": sub(
            '            SNOSI_BOOTC_SECURE_SUITE="$SNOSI_BOOTC_SECURE_SUITE" \\\n            ./test/bootc-secure-artifact-test.sh',
            "            ./test/bootc-secure-artifact-test.sh",
        ),
        "version label carries tag": sub(f'"org.opencontainers.image.version={VERSION}"', f'"org.opencontainers.image.version={TAG}"'),
        "push of version": sub(f'push-immutable-image.sh "$IMAGE" "{TAG}"', f'push-immutable-image.sh "$IMAGE" "{VERSION}"'),
        "verify of version": sub(f"          VERSION_TAG: {TAG}", f"          VERSION_TAG: {VERSION}"),
        "summary step removed": sub(f"      - name: {SUMMARY_STEP}\n", "      - name: Something else\n"),
        # ADR-0051: the move of :forky.
        "no automatic move": sub(f"      - name: {FORKY_STEP}\n", "      - name: Something else\n"),
        "move before the last check": lambda t: _swap_steps(
            t, "Re-verify key signature after attestation", FORKY_STEP
        ),
        "move despite a failed check": sub("if: steps.before_move", "if: always() && steps.before_move"),
        "move without a hold": sub("vars.FORKY_HOLD == '' && ", ""),
        "a hold that needs the value true": sub("vars.FORKY_HOLD == ''", "vars.FORKY_HOLD != 'true'"),
        "a move that ignores the check": sub("        if: steps.before_move.outputs.current == 'true'\n", ""),
        "a move that goes by the check before the push": sub("steps.before_move.outputs.current", "steps.head.outputs.current"),
        "no check before the move": sub(f"      - name: {MOVE_HEAD_STEP}\n", "      - name: Something else\n"),
        "a check before the move that cannot fail": sub(
            f"      - name: {MOVE_HEAD_STEP}\n", f"      - name: {MOVE_HEAD_STEP}\n        continue-on-error: true\n"
        ),
        "a check before the move that a hold does not skip": sub(MOVE_HEAD_KEYS[1], IF_CURRENT),
        "a hold that leaves no trace": sub(f"      - name: {HELD_STEP}\n", "      - name: Something else\n"),
        "a trace without a hold": sub("if: vars.FORKY_HOLD != '' && ", "if: "),
        "a summary that does not know of the hold": sub("          HELD: ${{ steps.held.outcome }}\n", ""),
        "a summary that does not know of the move": sub("          MOVED: ${{ steps.move.outcome }}\n", ""),
        "a dispatch that moves nothing counts as a move": sub(IF_MOVES + "\n", ""),
        "a dispatch that a hold stops": sub(IF_MOVES, "        if: vars.FORKY_HOLD == ''"),
        "promote job without its product in the name": sub(PROMOTE_NAME + "\n", ""),
        "publish job that can cancel runs": sub("      contents: read\n      packages: write\n", "      actions: write\n      contents: read\n      packages: write\n"),
        "move of another digest": sub(
            "        id: move\n        env:\n          IMAGE: ghcr.io/${{ github.repository_owner }}/${{ matrix.profile }}\n          DIGEST: ${{ steps.push.outputs.digest }}",
            "        id: move\n        env:\n          IMAGE: ghcr.io/${{ github.repository_owner }}/${{ matrix.profile }}\n          DIGEST: ${{ steps.version.outputs.tag }}",
        ),
        "a failed check that does not stop the job": sub(
            "      - name: Re-verify key signature after attestation\n",
            "      - name: Re-verify key signature after attestation\n        continue-on-error: true\n",
        ),
        # ADR-0041, ADR-0050: 1 concurrency group per product and per mode.
        "automatic runs that do not take turns": sub("&& 'automatic' ||", "&& github.sha ||"),
        "promotions that do not take turns as whole runs": sub("inputs.promote && format('promote-{0}', inputs.profile) || ", ""),
        "promotions of all products in 1 queue": sub("format('promote-{0}', inputs.profile)", "'promote'"),
        "dispatches that wait for automatic runs": sub(RUN_CONCURRENCY[0], "  group: ${{ github.workflow }}"),
        "a waiting run can be replaced": sub("  queue: max\n", ""),
        "a waiting publish job can be replaced": lambda t: _replace_nth(t, QUEUE + "\n", "", 1),
        "a waiting promote job can be replaced": sub_last(QUEUE + "\n", ""),
        "automatic runs that cancel each other": sub("  cancel-in-progress: false\n", "  cancel-in-progress: true\n"),
        # ADR-0050: only the head of main publishes.
        "a run with no product builds": sub(" &&\n      " + SELECTED, ""),
        "select does not take the answer": sub(CURRENT_ENV + "\n", ""),
        "no check before the builds": sub(f"      - name: {SELECT_HEAD_STEP}\n", "      - name: Something else\n"),
        "no check on pushes and daily runs": sub("if: ${{ !inputs.promote }}", "if: github.event_name == 'workflow_dispatch' && !inputs.promote"),
        "no check before the push": sub(f"      - name: {PUSH_HEAD_STEP}\n", "      - name: Something else\n"),
        "a check before the push that some events skip": sub(
            f"      - name: {PUSH_HEAD_STEP}\n",
            f"      - name: {PUSH_HEAD_STEP}\n        if: github.event_name == 'workflow_dispatch'\n",
        ),
        "a check before the push that cannot fail": sub(
            f"      - name: {PUSH_HEAD_STEP}\n", f"      - name: {PUSH_HEAD_STEP}\n        continue-on-error: true\n"
        ),
        "a check long before the push": lambda t: _swap_steps(t, PUSH_HEAD_STEP, "Build Image"),
        # ADR-0066: an outdated job ends early.
        "no check before the build": sub(f"      - name: {BUILD_HEAD_STEP}\n", "      - name: Something else\n"),
        "no check before the packaging": sub(f"      - name: {PACKAGE_HEAD_STEP}\n", "      - name: Something else\n"),
        "a check before the build that cannot fail": sub(
            f"      - name: {BUILD_HEAD_STEP}\n", f"      - name: {BUILD_HEAD_STEP}\n        continue-on-error: true\n"
        ),
        "a check after the build": lambda t: _swap_steps(t, BUILD_HEAD_STEP, "Build Image"),
        "a build that ignores the check": sub(f"      - name: Build Image\n{IF_BUILDS}\n", "      - name: Build Image\n"),
        "a build despite a failed step": sub(
            f"      - name: Build Image\n{IF_BUILDS}\n", f"      - name: Build Image\n{IF_BUILDS.replace('if: ', 'if: always() && ')}\n"
        ),
        "signing keys for an outdated commit": sub(f"      - name: {FIRST_PACKAGED}\n{IF_PACKAGES}\n", f"      - name: {FIRST_PACKAGED}\n"),
        "a packaging that goes by the check before the build": sub(
            f"      - name: Package image\n{IF_PACKAGES}\n", f"      - name: Package image\n{IF_BUILDS}\n"
        ),
        "a check that turns off a smoke test": sub(
            f"      - name: Refuse images containing frostyard-nbc\n{IF_PACKAGES}\n",
            "      - name: Refuse images containing frostyard-nbc\n        if: false\n",
        ),
        "Snow notes on every product": sub(f"{IF_BUILDS} && (matrix.profile == 'snow' || matrix.profile == 'snowfield')", IF_BUILDS),
        "signing keys that a failed job keeps": sub(
            "      - name: Remove protected bootc signing credentials\n        if: always()\n",
            f"      - name: Remove protected bootc signing credentials\n{IF_PACKAGES}\n",
        ),
        "a push without the check before the packaging": sub(f"        id: head\n{IF_PACKAGES}\n", "        id: head\n"),
        "a push that ignores the check": sub(f"      - name: {FIRST_CURRENT}\n{IF_CURRENT}\n", f"      - name: {FIRST_CURRENT}\n"),
        "a signature that ignores the check": sub(
            f"      - name: Sign SBOM\n{IF_CURRENT}\n", "      - name: Sign SBOM\n        if: always()\n"
        ),
        "a check after the push that cannot fail": sub(
            f"      - name: {LAST_CURRENT}\n", f"      - name: {LAST_CURRENT}\n        continue-on-error: true\n"
        ),
        "a summary that does not take the answer": sub_last(CURRENT_ENV + "\n", ""),
        "all products at the same time": sub("      max-parallel: 2\n", ""),
        # ADR-0050: a failed or hung product stops nothing else.
        "fail-fast left out": sub("      fail-fast: false\n", ""),
        "fail-fast true": sub("      fail-fast: false\n", "      fail-fast: true\n"),
        "a build that can hang": sub(STEP_TIMEOUT + "\n", ""),
        "a packaging step that can hang": sub_last(STEP_TIMEOUT + "\n", ""),
        "a job without its limit": sub(JOB_TIMEOUT + "\n", ""),
        "publish group without the product": sub(PUBLISH_GROUP, "      group: ${{ github.workflow }}-publish"),
        "publish group without the mode": sub(
            PUBLISH_GROUP, "      group: ${{ github.workflow }}-${{ matrix.profile }}"
        ),
        "promote group apart from publish": sub(
            PROMOTE_GROUP, "      group: ${{ github.workflow }}-${{ needs.select.outputs.profile }}-promote"
        ),
        "publish that cancels in progress": sub(NO_CANCEL, "      cancel-in-progress: true"),
        "promote that cancels in progress": sub_last(NO_CANCEL, "      cancel-in-progress: true"),
        "publish job without concurrency": sub(f"    concurrency:\n{PUBLISH_GROUP}\n{QUEUE}\n{NO_CANCEL}\n", ""),
        "step renamed": sub("      - name: Sign SBOM\n", "      - name: Sign the SBOM\n"),
        "credential compare dropped": sub(
            "          cmp -s /var/tmp/bootc-secure-credentials/mok.crt shared/native-ab/keys/mok-2026.crt || {",
            "          true || {",
        ),
        "cosign key changed": sub(
            'cosign sign --key env://COSIGN_PRIVATE_KEY --yes',
            'cosign sign --key env://OTHER_KEY --yes',
        ),
        "action pin drift": lambda t: sub(
            pin := _pin_line(t, "actions/attest-build-provenance"),
            re.sub(r"@[0-9a-f]{40}", "@" + "0" * 40, pin),
        )(t),
        # ADR-0040: the promote input and the forky-promote job.
        "promote input not boolean": sub("        type: boolean\n", "        type: string\n"),
        "promote input default true": sub("        type: boolean\n        default: false\n", "        type: boolean\n        default: true\n"),
        "source_tag input removed": sub("      source_tag:\n", "      source_ref:\n"),
        "source_tag accepted without promote": sub(SOURCE_TAG_REFUSAL, "if false; then"),
        "source_tag refusal does not fail": sub(
            '(ADR-0040)" >&2\n            exit 1\n          fi\n          if [[ $PROMOTE != true && $CURRENT',
            '(ADR-0040)" >&2\n          fi\n          if [[ $PROMOTE != true && $CURRENT',
        ),
        "publish job runs on promote": sub("&&\n      !inputs.promote &&\n", "&&\n"),
        "promote job runs without promote": sub("&&\n      inputs.promote\n", "&&\n      true\n"),
        "promote job main gate removed": lambda t: _replace_nth(t, "github.ref == 'refs/heads/main'", "true", 3),
        "promote job without needs": lambda t: _replace_nth(t, "    needs: select\n", "", 2),
        "promote job without environment": lambda t: _replace_nth(t, "    environment: native-build\n", "", 2),
        "promote job without forky suite": lambda t: _replace_nth(t, "      SNOSI_BOOTC_SECURE_SUITE: forky\n", "", 2),
        "promote job with id-token": sub("      packages: write\n    env:", "      packages: write\n      id-token: write\n    env:"),
        "promote job with attestations": sub("      packages: write\n    env:", "      packages: write\n      attestations: write\n    env:"),
        "promote job with contents write": sub("      contents: read\n      packages: write\n    env:", "      contents: write\n      packages: write\n    env:"),
        "source_tag interpolated into run": sub(SOURCE_MATCH, 'if [[ ! "${{ inputs.source_tag }}" =~ $re ]]; then'),
        "step output interpolated into run": sub('"$IMAGE" "$DIGEST" "$AUTH_FILE"\n', '"$IMAGE" "${{ steps.resolve.outputs.digest }}" "$AUTH_FILE"\n'),
        "source_tag env in another step": sub(
            "          PROFILE: ${{ needs.select.outputs.profile }}\n",
            "          PROFILE: ${{ needs.select.outputs.profile }}\n          TAG: ${{ inputs.source_tag }}\n",
        ),
        "weak source tag pattern": sub(SOURCE_PATTERN, "re='^forky-'"),
        "source tag check does not fail": sub(
            "found '$SOURCE_TAG'\" >&2\n            exit 1\n", "found '$SOURCE_TAG'\" >&2\n"
        ),
        "checkout keeps credentials": lambda t: _replace_nth(
            t, "persist-credentials: false", "persist-credentials: true", t.count("persist-credentials: false")
        ),
        "cosign pin differs from publish": _mutate_promote_cosign_release,
        "plan omits the previous digest": sub(PLAN_LINES[3] + "\n", ""),
        "plan after the move": lambda t: _swap_steps(t, RESOLVE_STEP, MOVE_STEP),
        "move before the signature verify": lambda t: _swap_steps(t, VERIFY_STEP, MOVE_STEP),
        "version check after the move": lambda t: _swap_steps(t, VERSION_STEP, MOVE_STEP),
        "version before the signature verify": lambda t: _swap_steps(t, VERIFY_STEP, VERSION_STEP),
        "signature verified on the tag": sub_last(VERIFY_COMMAND, 'cosign verify --new-bundle-format=false --key cosign.pub "$IMAGE:$SOURCE_TAG"'),
        "version checked on the tag": sub('"docker://$IMAGE@$DIGEST" "$VERSION"', '"docker://$IMAGE:forky" "$VERSION"'),
        "signature step removed": sub_last("          " + VERIFY_COMMAND + "\n", "          true\n"),
        "version step removed": sub(
            '          ./shared/outformat/image/check-image-version.sh \\\n            "docker://$IMAGE@$DIGEST" "$VERSION" "$AUTH_FILE"\n',
            "          true\n",
        ),
        "registry write after the move": sub_last(
            '          } >> "$GITHUB_STEP_SUMMARY"\n',
            '          } >> "$GITHUB_STEP_SUMMARY"\n          skopeo copy --all "docker://$IMAGE@$DIGEST" "docker://$IMAGE:stable"\n',
        ),
        "registry write before the move": sub_last(
            "          " + VERIFY_COMMAND + "\n",
            "          " + VERIFY_COMMAND + "\n          cosign sign --key cosign.key \"$IMAGE@$DIGEST\"\n",
        ),
        "promote job names latest": sub("- Moved \\`$IMAGE:forky\\`", "- Moved \\`$IMAGE:latest\\`"),
        "promote job moves latest": sub(MOVE_COMMAND.split(" \"$IMAGE\"")[0], "./shared/bootc-secure/ci/promote-published-image.sh"),
    }
    failures = 0
    if check(forky_text, images_text):
        # The mutations need the anchors of a clean workflow; main() prints
        # the real errors.
        print(f"{PREFIX} FAIL self-test baseline is not clean; mutations skipped", file=sys.stderr)
        return -1
    for name, mutate in cases.items():
        if not check(mutate(forky_text), images_text):
            print(f"{PREFIX} FAIL self-test mutation passed: {name}", file=sys.stderr)
            failures += 1
    # The select script itself: what it selects, and that the cases can fail.
    script = select_script(forky_text.splitlines())
    for error in select_run_errors(script):
        print(f"{PREFIX} FAIL {error}", file=sys.stderr)
        failures += 1
    script_cases = {
        "automatic runs miss a product": ("products=(floe snow snowfield sundog)", "products=(floe snow snowfield)"),
        "a dispatch publishes everything": ('products=("$PROFILE")', "products=(floe snow snowfield sundog)"),
        "select keeps only the last product": ("'$matrix + [", "'["),
        "a run that main has moved on from selects products": (" && $CURRENT != true ]]", " && $CURRENT == never ]]"),
        "a promotion needs the head of main": ("$PROMOTE != true && $CURRENT != true", "$CURRENT != true"),
    }
    # head_step_errors() holds both copies of this script to the same text.
    head = step_script(forky_text.splitlines(), PUSH_HEAD_STEP, JOB)
    head_cases = {
        "an old commit is current": ('[[ $head != "$GITHUB_SHA" ]] || current=true', "current=true"),
        "an unreadable head is an old commit": ("exit 1; }", "true; }"),
    }
    record = step_script(forky_text.splitlines(), SUMMARY_STEP, JOB)
    record_cases = {"the summary claims a publication": ("$CURRENT != true", "$CURRENT == never")}
    freshness = FRESHNESS.read_text()
    freshness_cases = {
        "reads only the first page": ("page++)); do", "page=99)); do"),
        "goes by the creation time": ("! $updated < $since", "! $created < $since"),
        "goes by the time of the run, not of the move": ("[[ ! $completed < $since ]] || continue", ""),
        "counts a skipped or failed move": ('select(.conclusion == "success") | ', ""),
        "counts a publication without a move": (' && $step == "$FORWARD"', ""),
        "does not count a move back": ("forky-promote ($product)", "never"),
        "does not know the old name of the job": ("$job != forky-promote ||", "$job != never ||"),
        "counts an old promotion that moved nothing": (" && previous != digest", ""),
        "does not say that it is held": ('reason="held by FORKY_HOLD at ${held[$product]}"', "true"),
        "does not find the hold": ('$step == "$HELD"', "$step == never"),
        "counts another branch": ("$branch == main && ", ""),
        "never fails": ("        rc=1\n", ""),
        "reads runs that nobody can rerun": ("    [[ ! $last < $oldest ]] || break\n", ""),
    }
    record_cases = {
        "the summary does not name the hold": ("held by FORKY_HOLD", "it is not newer"),
        "the summary mistakes a hold for a newer commit": ("$HELD == success", "$HELD == true"),
        "the summary claims a publication": ("$CURRENT != true", "$CURRENT == never"),
    }
    promote_record = step_script(forky_text.splitlines(), RECORD_STEP, PROMOTE_JOB)
    promote_record_cases = {"a move to the same image": ('$PREVIOUS == "$DIGEST"', "$PREVIOUS == never")}
    for text, checker, mutations in (
        (promote_record, promote_record_errors, promote_record_cases),
        (script, select_run_errors, script_cases),
        (head, head_errors, head_cases),
        (record, record_errors, record_cases),
        (freshness, freshness_errors, freshness_cases),
    ):
        if checker is not select_run_errors:
            for error in checker(text):
                print(f"{PREFIX} FAIL {error}", file=sys.stderr)
                failures += 1
        for name, (old, new) in mutations.items():
            if text.count(old) != 1 or not checker(text.replace(old, new)):
                print(f"{PREFIX} FAIL self-test script mutation passed: {name}", file=sys.stderr)
                failures += 1
    # The notice itself: nightly-compliance.yml must run the script.
    nightly = NIGHTLY.read_text()
    start, end = _job_span(nightly, "forky-freshness")
    nightly_cases = {
        "the notice removed": nightly[:start] + nightly[end:],
        "the notice does not run the script": nightly.replace("run: ./shared/bootc-secure/ci/check-forky-freshness.sh", "run: true"),
        "the notice cannot fail": nightly.replace("  forky-freshness:\n", "  forky-freshness:\n    continue-on-error: true\n"),
        "the notice is not daily": re.sub(r'cron: "(.*) \*"', r'cron: "\1 1"', nightly),
    }
    for name, text in nightly_cases.items():
        if not check_nightly(text):
            print(f"{PREFIX} FAIL self-test nightly mutation passed: {name}", file=sys.stderr)
            failures += 1
    # A new input that build-images.yml stops ignoring must fail here too, and
    # so must a path it starts to ignore.
    for name, old, new in (
        ("build-images.yml builds on docs", '      - "docs/**"\n', ""),
        ("build-images.yml ignores a new path", '      - "docs/**"\n', '      - "docs/**"\n      - "new/**"\n'),
    ):
        if old not in images_text or not check(forky_text, images_text.replace(old, new, 1)):
            print(f"{PREFIX} FAIL self-test mutation passed: {name}", file=sys.stderr)
            failures += 1
    # build-images.yml may drop its entry for the retired mechanics publisher.
    if check(forky_text, images_text.replace('      - ".github/workflows/build-mechanics.yml"\n', "")):
        print(f"{PREFIX} FAIL self-test: the workflow must pass without the build-mechanics.yml entry", file=sys.stderr)
        failures += 1
    gate_cases = (
        (LATEST_STEP, "if: ${{ !cancelled() }}"),
        ("Verify pushed secure image", "continue-on-error: true"),
    )
    for step, key in gate_cases:
        marker = f"      - name: {step}\n"
        mutated = sub(marker, f"{marker}        {key}\n")(images_text)
        mutant_steps = steps(job_block(mutated.splitlines(), "secure-build") or [])
        if not any(key in error and step in error for error in latest_promotion_errors(mutant_steps)):
            print(f"{PREFIX} FAIL self-test did not reject {step}: {key}", file=sys.stderr)
            failures += 1
    # Both workflows must fail on the last Syft attempt, even if they agree.
    soft_final_syft = sub("        id: syft-attempt-3\n", "        id: syft-attempt-3\n        continue-on-error: true\n")
    if not any(
        "'Download Syft (attempt 3)' has unexpected continue-on-error" in error
        for error in check(soft_final_syft(forky_text), soft_final_syft(images_text))
    ):
        print(f"{PREFIX} FAIL self-test accepted a non-blocking final Syft download", file=sys.stderr)
        failures += 1
    # A step added to secure-build that forky-publish lacks must fail too.
    images_mutated = images_text.replace(
        "      - name: Install ORAS\n",
        "      - name: New secure step\n        run: true\n\n      - name: Install ORAS\n",
        1,
    )
    if not check(forky_text, images_mutated):
        print(f"{PREFIX} FAIL self-test mutation passed: secure-build step added", file=sys.stderr)
        failures += 1
    # A product description changed in secure-build must fail the select table.
    images_mutated = images_text.replace('description: "Sundog Linux OS Image"', 'description: "Sundog OS"', 1)
    if images_mutated == images_text or not check(forky_text, images_mutated):
        print(f"{PREFIX} FAIL self-test mutation passed: secure-build description changed", file=sys.stderr)
        failures += 1
    # The pin mutation must not rest on the live pin: run it on another one.
    # Take the live pin from the fixture and bump its patch, so the fixture is
    # valid whatever release the workflows currently name.
    pin = re.compile(r'(cosign-release: ")(v\d+\.\d+\.\d+)(")')
    live_versions = {m.group(2) for m in pin.finditer(forky_text)}
    live_versions |= {m.group(2) for m in pin.finditer(images_text)}
    if len(live_versions) != 1:
        print(f"{PREFIX} FAIL self-test needs one live cosign-release version; found {sorted(live_versions)}", file=sys.stderr)
        failures += 1
    else:
        live = next(iter(live_versions))
        major, minor, patch = (int(part) for part in live[1:].split("."))
        alternate = f"v{major}.{minor}.{patch + 1}"
        count = len(pin.findall(forky_text))
        alt_forky, forky_count = pin.subn(rf"\g<1>{alternate}\g<3>", forky_text)
        alt_images, images_count = pin.subn(rf"\g<1>{alternate}\g<3>", images_text)
        if count < 2 or forky_count != count or images_count == 0:
            print(f"{PREFIX} FAIL self-test pin fixture is missing a cosign-release pin", file=sys.stderr)
            failures += 1
        elif check(alt_forky, alt_images):
            print(f"{PREFIX} FAIL self-test alternate-pin baseline is not clean", file=sys.stderr)
            failures += 1
        elif not check(_mutate_promote_cosign_release(alt_forky), alt_images):
            print(f"{PREFIX} FAIL self-test mutation passed: cosign pin differs on an alternate pin", file=sys.stderr)
            failures += 1
    extra = (script_cases, head_cases, record_cases, promote_record_cases, freshness_cases, nightly_cases, gate_cases)
    return len(cases) + sum(map(len, extra)) + 8 if failures == 0 else -failures


def main() -> int:
    forky_text = FORKY.read_text()
    images_text = BUILD_IMAGES.read_text()
    errors = check(forky_text, images_text) + check_nightly(NIGHTLY.read_text())
    if f"\t{COMMAND}" not in MAKEFILE.read_text():
        errors.append(f"Makefile verify must run {COMMAND}")
    if f"run: {COMMAND}" not in VALIDATE.read_text():
        errors.append(f"validate.yml must run {COMMAND}")
    if f"\t{HELPER_TEST}" not in MAKEFILE.read_text():
        errors.append(f"Makefile verify must run {HELPER_TEST}")
    if f"run: {HELPER_TEST}" not in VALIDATE.read_text():
        errors.append(f"validate.yml must run {HELPER_TEST}")
    cases = self_test(forky_text, images_text)
    if cases < 0:
        errors.append(f"{-cases} self-test case(s) failed")
    if errors:
        for error in errors:
            print(f"{PREFIX} FAIL {error}", file=sys.stderr)
        return 1
    print(f"{PREFIX} PASSED ({len(steps(job_block(forky_text.splitlines(), JOB) or []))} steps, {cases} self-test cases)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
