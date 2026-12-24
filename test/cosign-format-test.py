#!/usr/bin/env python3
"""Keep the legacy key-signature format where Cosign signs and verifies.

bootc's container policy reads the sha256-<digest>.sig attachment. Cosign 3.1.7
signs another format by default, and its verify --key refuses a digest that has
a certificate-signed provenance referrer unless told otherwise. This checks:

- the installer ISO's cosign.chroot fetches the pinned release through
  verified_download() and installs it with its wrapper; that pair signs and
  verifies a local file with a throwaway key, and refuses a wrong key and a
  changed file;
- the pinned release accepts the flags of each `cosign sign` and
  `cosign verify` command, and the wrapper's verify with Firn's arguments
  (against an address where nothing listens);
- each of those commands, and the wrapper, has the format flag, and all places
  name the same version;
- the digest line before each workflow command fails on an empty value.

Workflow wiring is not tested: which digest reaches a step, and whether a step
runs, is what the first publish shows. (test/bootc-secure-publication-test.sh
covers the arguments of verify-published-image.sh, with a stand-in for Cosign.)

It downloads the release (network needed) and runs it on x86_64 Linux. No real
key, registry or transparency log is used.
"""
import json
import os
import pathlib
import re
import shlex
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
IMAGE = "127.0.0.1:1/img"  # nothing listens there
DIGEST = "sha256:" + "0" * 64
FLAG = "--new-bundle-format=false"
NEEDED = {"sign": {FLAG, "--use-signing-config=false"}, "verify": {FLAG}}
# How many Cosign commands each file has, so that a lost or new one shows.
CALLS = {
    ".github/workflows/build-images.yml": 3,
    ".github/workflows/forky-publish.yml": 4,
    ".github/workflows/test-install.yml": 1,
    "shared/bootc-secure/ci/verify-published-image.sh": 1,
}
WRAPPER = "shared/firn-installer/scripts/build/cosign-wrapper.sh"
CHROOT = "shared/firn-installer/scripts/build/cosign.chroot"
MKOSI = "shared/firn-installer/mkosi.conf"
BINARY = "/usr/libexec/snosi/cosign"
# A command with its continuation lines.
CALL = re.compile(r"(?<![\w./-])cosign[ \t]+(sign|verify|attest|verify-attestation)(?![\w-])"
                  r"((?:\\\n|[^\n])*)")
GUARD = r'(?m)^ +(\[\[ "\$%s" =~ \^sha256:\[a-f0-9\]\{64\}\$ \]\] \|\| .*)$'


def run(command, cwd, env):
    return subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True)


def code_of(text):
    """The text without its comments; line numbers stay."""
    return re.sub(r"(?m)(^|[ \t])#.*$", "", text)


def not_once(need, command):
    """Whether the flag is anything but exactly `need`, given once: the last
    value counts, so another value or a second one is refused."""
    name = need.split("=")[0]
    words = shlex.split(command.replace("\\\n", " "))
    return [w for w in words if w.split("=")[0] == name] != [need]


def reaches_image(label, command, cwd, env):
    """The pinned cosign accepts the arguments, gets to the image and fails."""
    done = run(command, cwd, env)
    if done.returncode and f"{IMAGE.split('/')[0]}/v2/" in done.stderr:
        return []
    last = (done.stderr.strip().splitlines() or ["no output"])[-1]
    return [f"{label}: the pinned cosign did not get as far as the image "
            f"(exit {done.returncode}): {last[:200]}"]


class Sandbox:
    """A directory with throwaway keys, the installed pair and an offline environment."""

    def __init__(self, tmp):
        self.dir = pathlib.Path(tmp)
        self.dest = self.dir / "dest"
        self.installed = self.dest / "usr/bin/cosign"
        self.binary = self.dest / BINARY.lstrip("/")
        # A dead proxy: nothing here may reach a sigstore service or registry.
        self.env = {"PATH": "/usr/bin:/bin", "HOME": str(self.dir), "COSIGN_PASSWORD": "",
                    "HTTPS_PROXY": "http://127.0.0.1:9", "HTTP_PROXY": "http://127.0.0.1:9",
                    "SIGSTORE_REKOR_PUBLIC_KEY": str(self.dir / "cosign.pub")}

    def install(self):
        """The ISO's install step, with the real verified_download() and pins."""
        done = run(["bash", str(ROOT / CHROOT)], self.dir,
                   {**os.environ, "SRCDIR": str(ROOT), "DESTDIR": str(self.dest)})
        if done.returncode or not self.installed.is_file():
            return [f"{CHROOT}: does not install /usr/bin/cosign: {done.stderr.strip()}"]
        # The wrapper names the path it has on the medium; point it into DESTDIR.
        self.installed.write_text(
            self.installed.read_text().replace(BINARY, str(self.binary)))
        return []

    def make_keys(self):
        for name in ("cosign", "wrong"):
            done = run([str(self.installed), "generate-key-pair", "--output-key-prefix", name],
                       self.dir, self.env)
            if done.returncode:
                return [f"installed cosign cannot make a key: {done.stderr.strip()}"]
        self.env["COSIGN_PRIVATE_KEY"] = (self.dir / "cosign.key").read_text()
        return []

    def check_blob(self):
        """Sign and verify a local file through the installed wrapper."""
        data = self.dir / "file"
        data.write_text("snosi\n")
        sign = run([str(self.installed), "sign-blob", "--yes", "--key", "cosign.key", FLAG,
                    "--use-signing-config=false", "--tlog-upload=false",
                    "--output-signature", "file.sig", "file"], self.dir, self.env)
        if sign.returncode:
            return [f"installed cosign cannot sign a file: {sign.stderr.strip()}"]

        def verify(key):
            return run([str(self.installed), "verify-blob", FLAG, "--insecure-ignore-tlog=true",
                        "--key", key, "--signature", "file.sig", "file"], self.dir, self.env)

        errors = []
        good = verify("cosign.pub")
        if good.returncode:
            errors.append(f"installed cosign refuses a good signature: {good.stderr.strip()}")
        refused = [("a wrong key", verify("wrong.pub"))]
        data.write_text("changed\n")
        refused.append(("a changed file", verify("cosign.pub")))
        for what, done in refused:
            if not done.returncode or "invalid signature" not in done.stderr:
                errors.append(f"installed cosign does not refuse {what} (exit {done.returncode})")
        return errors

    def check_wrapper(self):
        """Firn's arguments through the installed wrapper get the format flag."""
        firn = ["verify", "--key", "cosign.pub", f"{IMAGE}@{DIGEST}"]
        errors = reaches_image("installed cosign verify", [str(self.installed), *firn],
                               self.dir, self.env)
        printer, copy = self.dir / "printer", self.dir / "wrapper-copy"
        printer.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
        copy.write_text(self.installed.read_text().replace(str(self.binary), str(printer)))
        for path in (printer, copy):
            path.chmod(0o755)
        got = run([str(copy), *firn], self.dir, self.env).stdout.splitlines()
        if got != ["verify", FLAG, *firn[1:]]:
            errors.append(f"{WRAPPER}: Firn's verify reaches cosign as {got}")
        return errors

    def check_places(self, files):
        """The format flag and one version are in every place."""
        errors = []
        for name in sorted(set(CALLS) | set(files)):
            calls = CALL.findall(code_of(files[name]))
            if len(calls) != CALLS.get(name, 0):
                errors.append(f"{name}: {len(calls)} Cosign commands, expected {CALLS.get(name, 0)}")
            for verb, rest in calls:
                for need in sorted(NEEDED.get(verb, ())):
                    if not_once(need, rest):
                        errors.append(f"{name}: `cosign {verb}` needs {need}, once and no other value")
        if not_once(FLAG, code_of((ROOT / WRAPPER).read_text())):
            errors.append(f"{WRAPPER}: needs {FLAG}, once and no other value")

        done = run([str(self.installed), "version", "--json"], self.dir, self.env)
        version = json.loads(done.stdout)["gitVersion"] if not done.returncode else done.stderr
        iso = json.loads((ROOT / "shared/download/image-checksums.json").read_text())["cosign-installer"]
        named = {"installed binary": version, "ISO version": "v" + iso["version"],
                 "ISO url": "".join(re.findall(r"/download/([^/]+)/", iso["url"]))}
        for path in sorted((ROOT / ".github/workflows").glob("*.yml")):
            text = path.read_text()
            pins = re.findall(r'(?m)^ +cosign-release: *"?([^"\s]*)', text)
            # An installer step without a pin takes the action's default.
            for i in range(max(len(pins), text.count("uses: sigstore/cosign-installer@"))):
                named[f"{path.name} #{i + 1}"] = pins[i] if i < len(pins) else "no pin"
        if len(set(named.values())) != 1:
            errors.append(f"Cosign moves by hand, all places together; they differ: {named}")
        return errors

    def check_flags(self, files):
        """The pinned cosign accepts the flags of each command."""
        errors = []
        for name in sorted(CALLS):
            for verb, rest in CALL.findall(code_of(files[name])):
                key = "env://COSIGN_PRIVATE_KEY" if verb == "sign" else "cosign.pub"
                flags = [w for w in rest.split() if w.startswith("--") and w != "--key"]
                errors += reaches_image(
                    f"{name}: cosign {verb} {' '.join(flags)}",
                    [str(self.binary), verb, "--key", key, *flags, f"{IMAGE}@{DIGEST}"],
                    self.dir, self.env)
        return errors

    def check_digest_lines(self, files):
        """The line that checks a command's digest fails when the digest is empty."""
        errors = []
        for name in sorted(n for n in CALLS if n.endswith(".yml")):
            code = code_of(files[name])
            for call in CALL.finditer(code):
                before = code[code.rfind("\n      - ", 0, call.start()):call.start()]
                for variable in re.findall(r"\$\{?(\w*DIGEST)\b", call.group(2)) or ["DIGEST"]:
                    line = re.search(GUARD % variable, before)
                    if not line or not run(["bash", "-e", "-c", line.group(1)], self.dir,
                                           {**self.env, variable: ""}).returncode:
                        errors.append(f"{name}: `cosign {call.group(1)}` can run with an empty "
                                      f"{variable}")
        return errors


def main():
    tracked = subprocess.run(
        ["git", "ls-files", "-z", "--", ".github/workflows", "shared", "scripts", "mkosi.*"],
        cwd=ROOT, check=True, capture_output=True, text=True).stdout.split("\0")
    files = {}
    for name in tracked:
        path = ROOT / name
        if not name or name == WRAPPER or name.endswith(".md") or not path.is_file() or path.is_symlink():
            continue
        try:
            files[name] = path.read_text()
        except UnicodeDecodeError:
            continue

    errors = []
    if f"BuildScripts=%D/{CHROOT}" not in (ROOT / MKOSI).read_text().splitlines():
        errors.append(f"{MKOSI}: does not run {CHROOT}")
    with tempfile.TemporaryDirectory() as tmp:
        sandbox = Sandbox(tmp)
        unusable = sandbox.install() or sandbox.make_keys()
        if unusable:
            errors += unusable
        else:
            errors += (sandbox.check_blob() + sandbox.check_wrapper() + sandbox.check_places(files)
                       + sandbox.check_flags(files) + sandbox.check_digest_lines(files))

    for error in errors:
        print(f"FAIL: {error}", file=sys.stderr)
    if not errors:
        print("PASS: the pinned Cosign signs, verifies and refuses; the format flag and "
              "one version are in every place")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
