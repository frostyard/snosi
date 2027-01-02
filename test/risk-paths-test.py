#!/usr/bin/env python3
import json
import re
import subprocess
from functools import lru_cache
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
RISK_PATH = ROOT / ".github/risk-paths.json"
POLICY_PATH = ROOT / "policies/agent-governance.json"
CALLER_PATH = ROOT / ".github/workflows/risk-paths.yml"
BUILD_PATH = ROOT / ".github/workflows/build.yml"
BUILD_IMAGES_PATH = ROOT / ".github/workflows/build-images.yml"
VALIDATE_PATH = ROOT / ".github/workflows/validate.yml"


def fail(message: str) -> None:
    raise SystemExit(f"risk-paths-test: {message}")


def reject_duplicate_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate key: {key}")
        result[key] = value
    return result


def expand_braces(glob: str):
    match = re.search(r"\{([^{}]+)\}", glob)
    if not match:
        return [glob]
    choices = match.group(1).split(",")
    prefix = glob[:match.start()]
    suffix = glob[match.end():]
    expansions = []
    for choice in choices:
        expansions.extend(expand_braces(prefix + choice + suffix))
    return expansions


def validate_glob(glob):
    errors = []
    if not isinstance(glob, str):
        return ["glob is not a string"]
    if not glob:
        return ["glob is empty"]
    if any(char in glob for char in "[]!\\"):
        errors.append("glob contains a forbidden character")
    depth = 0
    for char in glob:
        if char == "{":
            depth += 1
            if depth > 1:
                errors.append("nested brace groups are forbidden")
        elif char == "}":
            depth -= 1
            if depth < 0:
                errors.append("unmatched closing brace")
                depth = 0
    if depth > 0:
        errors.append("unmatched opening brace")
    if errors:
        return sorted(set(errors))

    expansion_count = 1
    for group in re.findall(r"\{([^{}]*)\}", glob):
        alternatives = group.split(",")
        if len(alternatives) < 2:
            errors.append("brace group has fewer than 2 alternatives")
        if any(alternative == "" for alternative in alternatives):
            errors.append("brace group has an empty alternative")
        expansion_count *= len(alternatives)
    # Count before expanding: 30 {a,b} groups would expand to 2**30 globs.
    if expansion_count > 256:
        errors.append("brace expansion exceeds 256 alternatives")
    if errors:
        return sorted(set(errors))

    expansions = expand_braces(glob)

    for expansion in expansions:
        if expansion.startswith("/"):
            errors.append("glob has a leading slash")
        if expansion.startswith("./"):
            errors.append("glob has a leading ./")
        segments = expansion.split("/")
        if any(segment == "" for segment in segments):
            errors.append("glob has an empty segment")
        if ".." in segments:
            errors.append("glob contains a .. segment")
        for segment in segments:
            if "**" in segment and segment != "**":
                errors.append("a segment containing ** must be exactly **")
    return sorted(set(errors))


def segment_matches(pattern: str, text: str):
    regex = ""
    for char in pattern:
        if char == "*":
            regex += ".*"
        elif char == "?":
            regex += "."
        else:
            regex += re.escape(char)
    return re.fullmatch(regex, text) is not None


def glob_matches(glob: str, path: str):
    glob_segments = glob.split("/")
    path_segments = path.split("/")

    @lru_cache(maxsize=None)
    def match(glob_index: int, path_index: int):
        if glob_index == len(glob_segments):
            return path_index == len(path_segments)
        glob_segment = glob_segments[glob_index]
        if glob_segment == "**":
            return match(glob_index + 1, path_index) or (
                path_index < len(path_segments) and match(glob_index, path_index + 1)
            )
        if path_index == len(path_segments):
            return False
        return segment_matches(glob_segment, path_segments[path_index]) and match(glob_index + 1, path_index + 1)

    return match(0, 0)


def covering_boundaries(entries, path):
    return [
        why.split(":", 1)[0]
        for glob, level, why in entries
        if level in ("L1", "L2")
        and any(glob_matches(expansion, path) for expansion in expand_braces(glob))
    ]


self_test_cases = 0
validation_cases = {
    "shared/bootc-secure/***": True,
    "a**": True,
    "{a}": True,
    "{a,}": True,
    "{a,{b,c}}": True,
    "a/../b": True,
    "/a": True,
    "./a": True,
    "a[b]": True,
    "a}b{c": True,
    "a{b,c": True,
    "{a,b}" * 8: False,
    "{a,b}" * 9: True,
    "{a,b}" * 30: True,
    "shared/**/**": False,
    ".github/workflows/{build,build-images}.yml": False,
}
for glob, must_fail in validation_cases.items():
    self_test_cases += 1
    if bool(validate_glob(glob)) != must_fail:
        fail(f"self-test failed for validate_glob({glob!r})")

matcher_cases = [
    ("shared/**/**", "shared/a", True),
    ("shared/**/**", "shared/a/b", True),
    ("**/x", "x", True),
    ("**/x", "a/b/x", True),
    ("**/x", "a/x/y", False),
    ("x*", "xy", True),
    ("x*", "a/xy", False),
    ("docs/*.md", "docs/.md", True),
    ("docs/*.md", "docs/a/b.md", False),
    ("**", ".github/x.yml", True),
]
for glob, path, expected in matcher_cases:
    self_test_cases += 1
    if glob_matches(glob, path) != expected:
        fail(f"self-test failed for matcher {glob!r}, {path!r}")

coverage_cases = [
    ([("x/**", "L3", "secure-boot: t")], "x/a", []),
    ([("x/**", "L4", "secure-boot: t")], "x/a", []),
    ([("x/**", "L2", "signing: t")], "x/a", ["signing"]),
    ([("x/**", "L1", "tpm: t")], "y/a", []),
]
for test_entries, path, expected in coverage_cases:
    self_test_cases += 1
    if covering_boundaries(test_entries, path) != expected:
        fail(f"self-test failed for covering_boundaries({test_entries!r}, {path!r})")


try:
    risk = json.loads(RISK_PATH.read_text(), object_pairs_hook=reject_duplicate_keys)
except (OSError, json.JSONDecodeError, ValueError) as error:
    fail(f"cannot load .github/risk-paths.json: {error}")

LEVELS = ("L1", "L2", "L3", "L4")

if not isinstance(risk, dict) or set(risk) != {"schema_version", "default_level", "paths"}:
    fail("top-level keys must be exactly schema_version, default_level and paths")
if isinstance(risk["schema_version"], bool) or not isinstance(risk["schema_version"], int):
    fail("schema_version must be the integer 2")
if risk["schema_version"] != 2:
    fail("schema_version must be 2")
if not isinstance(risk["default_level"], str) or risk["default_level"] not in LEVELS:
    fail("default_level must be one of L1, L2, L3, L4")

paths = risk["paths"]
if not isinstance(paths, list) or not paths:
    fail("paths must be a non-empty list")

globs = []
entries = []
for entry in paths:
    if not isinstance(entry, dict) or set(entry) != {"glob", "level", "why"}:
        fail("each risk-path entry must contain exactly glob, level and why")
    glob = entry["glob"]
    why = entry["why"]
    if not isinstance(glob, str) or not glob:
        fail("each glob must be a non-empty string")
    if not isinstance(entry["level"], str) or entry["level"] not in LEVELS:
        fail(f"each level must be one of L1, L2, L3, L4: {glob}")
    if not isinstance(why, str) or not why:
        fail("each why must be a non-empty string")
    if len(why) > 200:
        fail(f"why exceeds 200 characters: {glob}")
    glob_errors = validate_glob(glob)
    if glob_errors:
        fail(f"invalid glob {glob}: {', '.join(glob_errors)}")
    globs.append(glob)
    entries.append((glob, entry["level"], why))
if len(globs) != len(set(globs)):
    fail("globs must be unique")

try:
    policy = json.loads(POLICY_PATH.read_text())
except (OSError, json.JSONDecodeError) as error:
    fail(f"cannot load policies/agent-governance.json: {error}")
boundaries = policy.get("protectedBoundaries") if isinstance(policy, dict) else None
if not isinstance(boundaries, list) or not all(isinstance(item, str) for item in boundaries):
    fail("protectedBoundaries must be a list of names")
boundary_set = set(boundaries)
for glob, level, why in entries:
    match = re.fullmatch(r"([^:]+): (.+)", why)
    if not match:
        fail(f"why must use boundary: text form: {glob}")
    boundary, text = match.groups()
    if boundary not in boundary_set:
        fail(f"unknown protected boundary {boundary}: {glob}")
    if not text:
        fail(f"why text must not be empty: {glob}")

required_globs = {".github/risk-paths.json", ".github/workflows/risk-paths.yml", ".github/workflows/pr-triage-dispatch.yml"}
if not required_globs.issubset(set(globs)):
    fail("risk list must include the list and both caller globs")
# Rule C of core's risk-paths spec: in a version 2 list, every glob that matches
# the list or the caller is L1 or L2.
for glob, level, why in entries:
    expansions = expand_braces(glob)
    for required in sorted(required_globs):
        if any(glob_matches(expansion, required) for expansion in expansions):
            if level not in ("L1", "L2"):
                fail(f"{glob} matches the required path {required} at level {level}; it must be L1 or L2")

# Representative tracked paths that must stay covered, with the protected
# boundary their entry names. Removing or narrowing an entry fails here, not
# only in a later review (cross-review of #1215).
required_coverage = {
    ".github/risk-paths.json": "workflow-permissions",
    ".github/workflows/risk-paths.yml": "workflow-permissions",
    ".github/workflows/pr-triage-dispatch.yml": "workflow-permissions",
    "policies/agent-governance.json": "workflow-permissions",
    "shared/bootc-secure/mkosi.conf": "secure-boot",
    "shared/bootc-secure/tree/usr/libexec/snosi-bootc-bootloader-reconcile": "secure-boot",
    "shared/packages/bootc/mkosi.conf": "secure-boot",
    "shared/download/forky-versions.json": "secure-boot",
    "mkosi.profiles/snow/mkosi.conf": "secure-boot",
    "mkosi.profiles/sundog/mkosi.conf": "secure-boot",
    "shared/kernel/scripts/postinst/mkosi.postinst.chroot": "secure-boot",
    "shared/bootc-secure/check-unlock-layout.sh": "secure-boot",
    "mkosi.images/base/mkosi.extra/usr/libexec/snosi-network-is-metered": "update-verification",
    "shared/composition/snow/mkosi.conf": "update-verification",
    "shared/packages/snow/mkosi.conf": "update-verification",
    "shared/snow/tree/usr/lib/tmpfiles.d/gnome-remote-desktop-state.conf": "credentials",
    "shared/snow/finalize/gsconnect-package.chroot": "publication",
    "shared/snow/finalize/gsconnect-package.py": "publication",
    "shared/snow/finalize/gsconnect-guard.mjs": "publication",
    "shared/snow/finalize/gsconnect-lock-mode.mjs": "publication",
    "shared/snow/finalize/gnome-extensions.mjs": "publication",
    "shared/snow/tree/usr/libexec/snow-flatpak-update": "update-verification",
    "shared/snow/tree/usr/lib/systemd/user/snow-flatpak-update.service": "update-verification",
    "shared/snow/tree/usr/lib/systemd/user/snow-flatpak-update.timer": "update-verification",
    "shared/snow/tree/usr/lib/systemd/user/graphical-session.target.wants/snow-flatpak-update.timer": "update-verification",
    "shared/packages/sundog/mkosi.conf": "secure-boot",
    "shared/composition/sundog/var-outcomes.txt": "secure-boot",
    "mkosi.images/base/mkosi.extra/usr/bin/snosi-kargs": "tpm",
    "mkosi.images/base/mkosi.extra/usr/lib/snosi/esp.sh": "secure-boot",
    "mkosi.images/base/mkosi.extra/usr/lib/dracut/dracut.conf.d/20-tpm-luks.conf": "tpm",
    "mkosi.images/base/mkosi.extra/usr/lib/dracut/modules.d/95tss-user/module-setup.sh": "tpm",
    "shared/bootc-secure/tree/usr/lib/dracut/modules.d/90snosi-nvpcr-mask/module-setup.sh": "tpm",
    "shared/bootc-secure/tree/usr/lib/dracut/dracut.conf.d/36-nvpcr-mask.conf": "tpm",
    "shared/native-ab/keys/mok-2026.crt": "signing",
    "shared/sysext/keys/README.md": "signing",
    "mkosi.sandbox/etc/apt/keyrings/frostyard.gpg": "signing",
    "mkosi.images/base/mkosi.conf": "signing",
    "cosign.pub": "signing",
    "shared/security/no-private-keys.finalize": "credentials",
    "mkosi.images/base/mkosi.extra/usr/lib/snosi/bootc-transfer.sh": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/lib/snosi/containers/bootc-transfer.conf": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/lib/snosi/containers/bootc-transfer-storage.conf": "update-verification",
    "shared/outformat/image/finalize/bootc-transfer.finalize": "update-verification",
    "shared/outformat/image/mkosi.conf": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/libexec/bootc-update-stage": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system/bootc-update-stage.service": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system/bootc-update-stage.timer": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system/snosi-update-unmetered@.service": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system/bootc-update-stage.service.d/10-space-notice.conf": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system/bootc-update-stage.timer.d/10-metered.conf": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system/updex-update.timer.d/10-metered.conf": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system/brew-update.service": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system/brew-update.timer": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system/brew-upgrade.service": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system/brew-upgrade.timer": "update-verification",
    "shared/snow/tree/usr/lib/systemd/system-preset/01-homebrew.preset": "update-verification",
    "shared/snow/tree/usr/libexec/snosi-update-unmetered": "update-verification",
    "shared/composition/snow/mkosi.conf": "update-verification",
    "mkosi.images/base/mkosi.extra/etc/update-motd.d/86-bootc-update-staged": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system-preset/04-bootc-update.preset": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system-preset/05-updex.preset": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/bin/snosi-stream": "update-verification",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system/bootc-finalize-staged.service.d/10-durable.conf": "secure-boot",
    "shared/outformat/image/mkosi.conf": "secure-boot",
    "shared/outformat/image/finalize/bootc-finalize-durable.finalize": "secure-boot",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system/snosi-system-image.socket": "authentication",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system/snosi-system-image@.service": "authentication",
    "mkosi.images/base/mkosi.extra/usr/share/polkit-1/actions/org.frostyard.SystemImage.policy": "authentication",
    "mkosi.images/base/mkosi.extra/usr/lib/sysupdate.1password.d/1password.transfer": "update-verification",
    "shared/download/verify-attestations.sh": "update-verification",
    "shared/download/verified-download.sh": "update-verification",
    "shared/download/sysext-checksums.json": "update-verification",
    "shared/download/image-checksums.json": "update-verification",
    "shared/snosi-report/tree/usr/libexec/snosi-health-report": "publication",
    "shared/snosi-report/tree/usr/lib/systemd/system-preset/06-snosi-health-report.preset": "publication",
    ".github/workflows/build.yml": "publication",
    ".github/workflows/build-images.yml": "publication",
    ".github/workflows/build-installer-iso.yml": "publication",
    ".github/workflows/deploy-native-installer-redirect.yml": "publication",
    ".github/workflows/forky-publish.yml": "publication",
    "shared/native-ab/publish/promote.sh": "publication",
    "scripts/recompress-new-sysexts.sh": "publication",
    "shared/outformat/image/buildah-package.sh": "publication",
    "workers/native-installer-redirect/package.json": "publication",
    "workers/native-installer-redirect/src/index.ts": "publication",
    "workers/native-installer-redirect/test/index.test.ts": "publication",
    "workers/native-installer-redirect/tsconfig.json": "publication",
    "workers/native-installer-redirect/vitest.config.ts": "publication",
    "workers/native-installer-redirect/worker-configuration.d.ts": "publication",
    "workers/native-installer-redirect/wrangler.jsonc": "publication",
    "mkosi.images/base/mkosi.extra/usr/libexec/snosi-etc-drift-report": "authentication",
    "mkosi.images/himmelblau/mkosi.extra/usr/bin/snosi-himmelblau-setup": "authentication",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system/preset-migration.service": "authentication",
    "mkosi.images/base/mkosi.extra/usr/lib/systemd/system/sysinit.target.wants/preset-migration.service": "authentication",
    "shared/snow/tree/usr/lib/systemd/system-preset/08-snow-ssh.preset": "authentication",
    "shared/snow/tree/usr/lib/systemd/system-preset/09-snow-scanner.preset": "authentication",
    "shared/floe/tree/usr/lib/systemd/system-preset/09-floe-scanner.preset": "authentication",
    "shared/snow/tree/usr/lib/systemd/system/snow-ssh-first-boot.service": "authentication",
    "shared/snow/tree/usr/lib/systemd/system/multi-user.target.wants/snow-ssh-first-boot.service": "authentication",
    "shared/snow/tree/usr/lib/systemd/system/preset-migration.service.d/10-legacy-ssh.conf": "authentication",
    "shared/snow/tree/usr/libexec/snow-ssh-first-boot": "authentication",
    "shared/snow/finalize/ssh-default.finalize": "authentication",
    "mkosi.profiles/firn-installer/mkosi.conf": "destructive-disk-operations",
    "shared/firn-installer/catalog.json": "installer",
}
# The shared Snow composition also wires the completion hooks; require authentication coverage.
completion_coverage = {
    "shared/composition/snow/mkosi.conf": "authentication",
    "shared/snow/scripts/postinstall/brew-completion.chroot": "authentication",
    "shared/snow/scripts/postinstall/brew-zsh-completion.chroot": "authentication",
    "shared/snow/tree/etc/bash_completion.d/snow-brew.sh": "authentication",
}
dpkg_coverage = (
    "shared/outformat/image/dpkg.conf",
    "shared/outformat/image/finalize/package-metadata.finalize",
    "shared/outformat/image/tree/usr/libexec/snosi-dpkg-info-migrate",
    "shared/outformat/image/tree/usr/lib/systemd/system/snosi-dpkg-info-migrate.service",
    "shared/outformat/image/tree/usr/lib/systemd/system/systemd-tmpfiles-setup.service.wants/snosi-dpkg-info-migrate.service",
    "mkosi.images/base/mkosi.extra/usr/lib/tmpfiles.d/dpkg.conf",
    "mkosi.images/base/mkosi.extra/usr/lib/tmpfiles.d/apt.conf",
    "shared/snow/tree/usr/lib/tmpfiles.d/apt.conf",
    "shared/floe/tree/usr/lib/tmpfiles.d/apt.conf",
    "shared/composition/floe/mkosi.conf",
    "shared/composition/snow/mkosi.conf",
    "shared/composition/sundog/mkosi.conf",
)
for path in dpkg_coverage:
    if "destructive-disk-operations" not in covering_boundaries(entries, path):
        fail(f"{path} must have destructive-disk-operations coverage")
for path, boundary in (*required_coverage.items(), *completion_coverage.items()):
    covering = covering_boundaries(entries, path)
    if boundary not in covering:
        fail(f"{path} must be covered by an entry whose why names {boundary} (got {covering or 'none'})")

git_result = subprocess.run(
    ["git", "-C", str(ROOT), "ls-files", "-z"],
    capture_output=True,
    check=False,
)
if git_result.returncode != 0:
    fail("cannot obtain tracked files: git ls-files failed")
tracked_files = set(filter(None, git_result.stdout.decode("utf-8", "surrogateescape").split("\0")))
if not tracked_files:
    fail("cannot obtain tracked files: git ls-files returned no files")

for glob in globs:
    expansions = expand_braces(glob)
    wildcard = any("*" in expansion or "?" in expansion for expansion in expansions)
    if not wildcard:
        for expansion in expansions:
            if expansion not in tracked_files:
                fail(f"stale risk-path glob: {glob}")
    else:
        matched = False
        for expansion in expansions:
            if any(glob_matches(expansion, tracked_file) for tracked_file in tracked_files):
                matched = True
                break
        if not matched:
            fail(f"stale risk-path glob: {glob}")

coverage_paths = required_coverage.keys() | completion_coverage.keys() | set(dpkg_coverage)
for path in sorted(coverage_paths):
    if path not in tracked_files:
        fail(f"coverage path {path} is not a tracked file; update the coverage list")

unlock_prefix = "shared/bootc-secure/tree/usr/lib/dracut/modules.d/91snosi-unlock-layout/"
unlock_files = sorted(path for path in tracked_files if path.startswith(unlock_prefix))
if not unlock_files:
    fail("no tracked startup keyboard module files found")
for path in unlock_files:
    if not {"secure-boot", "tpm"}.intersection(covering_boundaries(entries, path)):
        fail(f"{path} must have secure-boot or TPM coverage")

# The lockfile is the only Worker file exempt from L1 publication coverage.
# Check tracked files, not only required_coverage, so a new deploy input fails
# until its risk-path entry is added.
worker_prefix = "workers/native-installer-redirect/"
worker_lockfile = worker_prefix + "package-lock.json"
worker_files = sorted(path for path in tracked_files if path.startswith(worker_prefix) and path != worker_lockfile)
if not worker_files:
    fail("no tracked redirect Worker files found")
worker_errors = []
for path in worker_files:
    if not any(
        level == "L1" and why.startswith("publication:")
        and any(glob_matches(expansion, path) for expansion in expand_braces(glob))
        for glob, level, why in entries
    ):
        worker_errors.append(f"{path} must have L1 publication coverage")
for glob, level, why in entries:
    if level in ("L1", "L2") and any(
        glob_matches(expansion, worker_lockfile) for expansion in expand_braces(glob)
    ):
        worker_errors.append(f"{worker_lockfile} must not match {level} entry {glob}")

# Read the small Dependabot entry blocks without requiring PyYAML.
try:
    dependabot = (ROOT / ".github/dependabot.yml").read_text()
except OSError as error:
    fail(f"cannot load .github/dependabot.yml: {error}")
worker_npm_entries = []
for block in re.split(r"(?=^  - package-ecosystem:)", dependabot, flags=re.MULTILINE):
    if not block.startswith("  - package-ecosystem:"):
        continue
    fields = {}
    for line in block.splitlines():
        match = re.fullmatch(r"(?:  - |    )([a-z-]+):\s*([^#]*?)(?:\s+#.*)?", line)
        if match:
            fields[match.group(1)] = match.group(2).strip().strip("\"'")
    if fields.get("package-ecosystem") == "npm" and fields.get("directory") == "/" + worker_prefix.rstrip("/"):
        worker_npm_entries.append(fields)
if len(worker_npm_entries) != 1 or worker_npm_entries[0].get("versioning-strategy") != "lockfile-only":
    strategies = [entry.get("versioning-strategy") for entry in worker_npm_entries]
    worker_errors.append(
        "redirect Worker npm Dependabot entry must set versioning-strategy: lockfile-only; "
        f"found {len(worker_npm_entries)} matching npm entries, versioning-strategy values read: {strategies!r}"
    )
if worker_errors:
    fail("; ".join(worker_errors))

# Registry-only SHA-512 packages guard lockfile changes that no longer get L1.
try:
    lockfile = json.loads((ROOT / worker_lockfile).read_text(), object_pairs_hook=reject_duplicate_keys)
except (OSError, json.JSONDecodeError, ValueError) as error:
    fail(f"cannot load {worker_lockfile}: {error}")
packages = lockfile.get("packages") if isinstance(lockfile, dict) else None
if not isinstance(packages, dict) or not packages:
    fail("redirect Worker lockfile must contain packages")
resolved_packages = 0
for key, package in packages.items():
    if not isinstance(package, dict):
        fail(f"redirect Worker lockfile package {key!r} must be an object")
    if key == "" or package.get("link") is True:
        continue
    name = key.rsplit("node_modules/", 1)[-1]
    if "name" in package and package["name"] != name:
        fail(f"redirect Worker lockfile package {key!r} name mismatch: expected {name!r}, got {package['name']!r}")
    version = package.get("version")
    if not isinstance(name, str) or not name:
        fail(f"redirect Worker lockfile package {key!r} must have a non-empty string name")
    if not isinstance(version, str):
        fail(f"redirect Worker lockfile package {key!r} must have a string version")
    basename = name.split("/", 1)[-1] if name.startswith("@") else name
    expected = f"https://registry.npmjs.org/{name}/-/{basename}-{version}.tgz"
    resolved = package.get("resolved")
    if resolved != expected:
        fail(f"redirect Worker lockfile package {key!r} resolved mismatch: expected {expected!r}, got {resolved!r}")
    resolved_packages += 1
    integrity = package.get("integrity")
    if not isinstance(integrity, str) or not integrity.startswith("sha512-"):
        fail(f"redirect Worker lockfile package {key!r} integrity must start with sha512-")
if not resolved_packages:
    fail("redirect Worker lockfile has no resolved packages to check")

try:
    caller = CALLER_PATH.read_text()
except OSError as error:
    fail(f"cannot load .github/workflows/risk-paths.yml: {error}")
if "  pull_request_target:" not in caller:
    fail("caller must contain pull_request_target")
if "    types: [opened, synchronize, reopened, edited, labeled]" not in caller:
    fail("caller types must remain the documented pull_request_target types")
if re.search(r"^  merge_group:", caller, re.MULTILINE):
    fail("caller must not contain merge_group")
if re.search(r"^  pull_request:$", caller, re.MULTILINE):
    fail("caller must not use the pull_request trigger")
if "actions/checkout" in caller:
    fail("caller must not check out pull request code")
if "secrets:" in caller:
    fail("caller must not declare secrets")
if not re.search(r"^permissions: \{\}$", caller, re.MULTILINE):
    fail("caller top-level permissions must be {}")

permission_lines = []
for line in caller.splitlines():
    match = re.match(r"^([ ]+[a-z-]+):[ ]*(read|write|none)\b", line)
    if match:
        permission_lines.append(f"{match.group(1)}: {match.group(2)}")
if len(permission_lines) != 2:
    fail("job permissions must be exactly contents: read and pull-requests: write")
if set(permission_lines) != {"      contents: read", "      pull-requests: write"}:
    fail("job permissions must be exactly contents: read and pull-requests: write")

uses_lines = re.findall(r"^[ -]*uses:.*$", caller, re.MULTILINE)
if len(uses_lines) != 1:
    fail("caller must contain exactly one uses line")
if not re.fullmatch(r"    uses: frostyard/core/\.github/workflows/pr-triage\.yml@[0-9a-f]{40}( #.*)?", uses_lines[0]):
    fail("uses line must pin the core pr-triage workflow to a 40-character commit")

# An edit of the list or its caller must start no build. build-images.yml ignores
# both, on a push and on a pull request; build.yml names only its own inputs in
# a paths list, so it must not name them (ADR-0066).
for workflow_path, count in ((BUILD_PATH, 0), (BUILD_IMAGES_PATH, 2)):
    try:
        workflow = workflow_path.read_text()
    except OSError as error:
        fail(f"cannot load {workflow_path.relative_to(ROOT)}: {error}")
    if (filters := re.findall(r"^    (paths(?:-ignore)?):$", workflow, re.MULTILINE)) != ["paths-ignore" if count else "paths"] * 2:
        fail(f"{workflow_path.relative_to(ROOT)} has another path filter: {filters}")
    for path in (".github/risk-paths.json", ".github/workflows/risk-paths.yml"):
        if (found := workflow.count(f'- "{path}"')) != count:
            fail(f"{workflow_path.relative_to(ROOT)} must name {path} {count} times in its path filters; found {found}")

try:
    validate = VALIDATE_PATH.read_text()
except OSError as error:
    fail(f"cannot load .github/workflows/validate.yml: {error}")
command = "python3 ./test/risk-paths-test.py"
if validate.count(command) != 1:
    fail("validate.yml must run risk-paths-test.py exactly once")

l1_entries = sum(1 for glob, level, why in entries if level == "L1")
print(f"risk-paths-test: PASSED ({len(entries)} entries, {l1_entries} at L1, {len(tracked_files)} tracked files, {self_test_cases} self-test cases, {len(coverage_paths)} coverage paths, {len(unlock_files)} startup keyboard files, {len(worker_files)} Worker L1 files, {resolved_packages} registry/SHA-512 packages)")
