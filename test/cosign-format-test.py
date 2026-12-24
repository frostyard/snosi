#!/usr/bin/env python3
"""Keep the legacy key-signature format where Cosign signs and verifies.

bootc's container policy reads the sha256-<digest>.sig attachment. Cosign 3.1.7
signs another format by default, and its verify --key refuses a digest that has
a certificate-signed provenance referrer unless told otherwise. A lost flag or a
call that no longer runs would only show in a publish job or on an installer
medium, so this runs them here:

- the installer ISO's cosign.chroot fetches the pinned release through
  verified_download() and installs it with its wrapper; that pair signs and
  verifies a local file with a throwaway key;
- each workflow step, and the installed wrapper, run with the pinned Cosign
  against an address where nothing listens, so it must accept the arguments and
  fail; and with a recorder, to compare every argument and the exit status.

No step is handed a digest by this test: every digest input in these workflows
(signing, attesting, SBOM upload, verifying and the rest) is resolved from its
binding to a step or job output, or GITHUB_ENV, by running the producing step
with stubbed tools (see Bindings). It also checks that all places name the same
Cosign version.

It downloads the release (network needed) and runs it on x86_64 Linux. No real
key, registry or transparency log is used.
(test/bootc-secure-publication-test.sh covers verify-published-image.sh.)
"""
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
REASON = "# --new-bundle-format=false: "
BUILD = ".github/workflows/build-images.yml"
FORKY = ".github/workflows/forky-publish.yml"
INSTALL = ".github/workflows/test-install.yml"
IMAGE = "127.0.0.1:1/img"  # nothing listens there
DIGEST = "sha256:" + "0" * 64
SBOM = "sha256:" + "1" * 64
SIGN = ["sign", "--key", "env://COSIGN_PRIVATE_KEY", "--yes",
        "--new-bundle-format=false", "--use-signing-config=false"]
VERIFY = ["verify", "--new-bundle-format=false", "--key", "cosign.pub"]
# (file, step) -> the Cosign call that running the step must make.
STEPS = {
    (BUILD, "Sign immutable image digest"): [*SIGN, f"{IMAGE}@{DIGEST}"],
    (BUILD, "Sign SBOM"): [*SIGN, f"{IMAGE}@{SBOM}"],
    (BUILD, "Re-verify key signature after attestation"): [*VERIFY, f"{IMAGE}@{DIGEST}"],
    (FORKY, "Sign immutable image digest"): [*SIGN, f"{IMAGE}@{DIGEST}"],
    (FORKY, "Sign SBOM"): [*SIGN, f"{IMAGE}@{SBOM}"],
    (FORKY, "Re-verify key signature after attestation"): [*VERIFY, f"{IMAGE}@{DIGEST}"],
    (FORKY, "Verify the signature of the source digest"): [*VERIFY, f"{IMAGE}@{DIGEST}"],
    (INSTALL, "Verify image signature"): [*VERIFY, f"{IMAGE}@{DIGEST}"],
}
# How many lines of each file name a Cosign call, so that a new one is added here.
MENTIONS = {
    BUILD: 3,
    FORKY: 4,
    INSTALL: 1,
    "shared/bootc-secure/ci/verify-published-image.sh": 1,
}
WRAPPER = "shared/firn-installer/scripts/build/cosign-wrapper.sh"
CHROOT = "shared/firn-installer/scripts/build/cosign.chroot"
MKOSI = "shared/firn-installer/mkosi.conf"
BINARY = "/usr/libexec/snosi/cosign"
# The digest input that an action cannot do without.
ACTION_INPUTS = {"actions/attest-build-provenance": "subject-digest"}
CALL = re.compile(r"(?<![\w./-])cosign\s+(sign|verify|attest|verify-attestation)(?![\w-])")
# Records each argument on its own and exits with the status it is given.
RECORDER = '#!/bin/sh\nprintf \'%s\\0\' "$#" "$@" >>"$STUB_LOG"\nexit "$STUB_STATUS"\n'


def executable(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(0o755)


def run(command, cwd, env):
    return subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True)


def compare_call(label, command, cwd, env, want):
    """Run with the recorder as cosign: exactly `want`, and its exit status."""
    errors = []
    log = pathlib.Path(cwd, "calls")
    for status in (0, 23):
        log.write_text("")
        done = run(command, cwd, {**env, "STUB_LOG": str(log), "STUB_STATUS": str(status)})
        words, calls = log.read_text().split("\0")[:-1], []
        while words:
            count = int(words[0])
            calls.append(words[1:count + 1])
            words = words[count + 1:]
        if (done.returncode, calls) != (status, [want]):
            errors.append(f"{label}: with cosign exit {status}, exit {done.returncode} "
                          f"and calls {calls}; expected [{want}]")
    return errors


def reaches_image(label, command, cwd, env):
    """Run with the pinned cosign: it accepts the arguments and its failure shows."""
    done = run(command, cwd, env)
    if done.returncode and f"{IMAGE.split('/')[0]}/v2/" in done.stderr:
        return []
    last = (done.stderr.strip().splitlines() or ["no output"])[-1]
    return [f"{label}: the pinned cosign did not get as far as the image "
            f"(exit {done.returncode}): {last[:200]}"]


def step_script(text, name):
    """The run block of the step `name`, or None if it can be skipped or ignored."""
    match = re.search(rf"(?m)^      - name: {re.escape(name)}\n((?:(?:        .*)?\n)+)", text)
    if not match or re.search(r"(?m)^        (if|continue-on-error):", match.group(1)):
        return None
    block = re.search(r"(?m)^        run: \|\n((?:(?:          .*)?\n)+)", match.group(1))
    return block and re.sub(r"(?m)^          ", "", block.group(1))


def jobs_of(text):
    """{job name: its text} of a workflow."""
    parts = re.split(r"(?m)^  ([\w-]+):[ \t]*\n", text.split("\njobs:\n", 1)[1])
    return dict(zip(parts[1::2], parts[2::2]))


def mapping(block, key, indent):
    """The `key:` mapping at `indent` spaces, as {name: raw value}."""
    match = re.search(rf"(?m)^ {{{indent}}}{key}:\n((?:(?: {{{indent + 1},}}.*)?\n)+)", block)
    entries = rf"(?m)^ {{{indent + 2}}}([\w-]+): *(.*)$"
    return dict(re.findall(entries, match.group(1))) if match else {}


def steps_of(job):
    steps = []
    for chunk in re.split(r"(?m)^(?=      - )", job)[1:]:
        chunk = "        " + chunk[8:]

        def field(key):
            found = re.search(rf"(?m)^        {key}: *(.*)$", chunk)
            return found.group(1) if found else ""

        run = field("run")
        if run.startswith(("|", ">")):
            block = re.search(r"(?m)^        run: .*\n((?:(?:          .*)?\n)+)", chunk)
            run = re.sub(r"(?m)^          ", "", block.group(1))
        steps.append({"name": field("name") or field("uses"), "id": field("id"),
                      "uses": field("uses").split("@")[0], "run": run,
                      "env": mapping(chunk, "env", 8), "with": mapping(chunk, "with", 8),
                      "skippable": bool(field("if") or field("continue-on-error"))})
    return steps


class Bindings:
    """Where each digest that a workflow step takes comes from. A value is what
    the producing step writes when it runs here; None means it cannot be
    resolved."""

    def __init__(self, sandbox, text):
        self.sandbox = sandbox
        self.jobs = {name: (mapping(job, "env", 4), mapping(job, "outputs", 4), steps_of(job))
                     for name, job in jobs_of(text).items()}
        # A step that a digest is read from: its outputs count, whatever the name.
        self.producers = set(re.findall(r"(?i)\bsteps\.([\w-]+)\.outputs\.\w*digest", text))
        self.ran = {}

    def is_digest(self, job, at, name, raw):
        """Whether the binding `name: raw` of step `at` carries a digest."""
        read = set(re.findall(r"\bsteps\.([\w-]+)\.", raw))
        unknown = read - {step["id"] for step in self.jobs[job][2][:at]}
        return "digest" in f"{name} {raw}".lower() or bool(read & self.producers or unknown)

    def expression(self, job, at, expression):
        """The value of an Actions expression read by step number `at` of `job`."""
        step = re.fullmatch(r"steps\.([\w-]+)\.outputs\.([\w-]+)", expression)
        if step:
            for index, other in enumerate(self.jobs[job][2][:at]):
                if other["id"] == step.group(1):
                    return self.written(job, index)[0].get(step.group(2))
        need = re.fullmatch(r"needs\.([\w-]+)\.outputs\.([\w-]+)", expression)
        if need and need.group(1) in self.jobs:
            _, outputs, steps = self.jobs[need.group(1)]
            return self.binding(need.group(1), len(steps), outputs.get(need.group(2), ""))
        return None

    def binding(self, job, at, raw):
        found = re.fullmatch(r"\$\{\{ *(.*?) *\}\}", raw)
        return self.expression(job, at, found.group(1)) if found else None

    def variables(self, job, at):
        """The digest variables that step takes from outside its own script."""
        job_env, _, steps = self.jobs[job]
        step = steps[at]
        code = "\n".join(l for l in step["run"].splitlines() if not l.lstrip().startswith("#"))
        names = {k for k, v in step["env"].items() if self.is_digest(job, at, k, v)}
        for name in re.findall(r"\$\{?#?(\w*(?i:digest)\w*)", code):
            if not re.search(rf"(?m)(?:^|[;&|(]|\b(?:local|export|declare|readonly) )[ \t]*{name}=", code):
                names.add(name)
        values = {}
        for name in names:
            raw = step["env"].get(name, job_env.get(name))
            if raw is not None:
                values[name] = self.binding(job, at, raw)
                continue
            values[name] = None
            for index in reversed(range(at)):
                if "GITHUB_ENV" in steps[index]["run"] and name in self.written(job, index)[1]:
                    values[name] = self.written(job, index)[1][name]
                    break
        return values

    def inputs(self, job, at):
        """{input: value} for every digest input of the step."""
        step = self.jobs[job][2][at]
        values = self.variables(job, at)
        for name, raw in step["with"].items():
            if self.is_digest(job, at, name, raw):
                values[name] = self.binding(job, at, raw)
        for expression in re.findall(r"\$\{\{ *(.*?) *\}\}", step["run"]):
            if self.is_digest(job, at, "", expression):
                values[expression] = self.expression(job, at, expression)
        required = ACTION_INPUTS.get(step["uses"])
        if required:
            values.setdefault(required, None)
        return values

    def written(self, job, at):
        """(outputs, environment) that a step writes, run with stubbed tools."""
        if (job, at) not in self.ran:
            step, self.ran[job, at] = self.jobs[job][2][at], ({}, {})
            if step["run"] and not step["skippable"]:
                def fill(found):
                    if not self.is_digest(job, at, "", found.group(1)):
                        return "x"
                    return self.expression(job, at, found.group(1)) or ""

                script = re.sub(r"\$\{\{ *(.*?) *\}\}", fill, step["run"])
                taken = {k: v or "" for k, v in self.variables(job, at).items()}
                self.ran[job, at] = self.sandbox.produce(script, taken)
        return self.ran[job, at]


def check_bindings(sandbox, name, text):
    """(errors, {step: its digest variables}) for every step of a workflow."""
    errors, variables, bindings = [], {}, Bindings(sandbox, text)
    for job, (_, _, steps) in bindings.jobs.items():
        for at, step in enumerate(steps):
            for label, value in bindings.inputs(job, at).items():
                if value != (SBOM if "sbom" in label.lower() else DIGEST):
                    errors.append(f"{name}: step '{step['name']}': cannot resolve {label} "
                                  f"to its digest (got {value!r})")
            variables[step["name"]] = {k: v or "" for k, v in bindings.variables(job, at).items()}
    return errors, variables


class Sandbox:
    """A directory with throwaway keys, the installed pair and an offline environment."""

    def __init__(self, tmp):
        self.dir = pathlib.Path(tmp)
        self.dest = self.dir / "dest"
        self.installed = self.dest / "usr/bin/cosign"
        self.binary = self.dest / BINARY.lstrip("/")
        self.stubs = self.dir / "stubs"
        executable(self.stubs / "recorder/cosign", RECORDER)
        executable(self.stubs / "tools/skopeo", f"#!/bin/sh\necho {DIGEST}\n")
        # For the producing steps: the push script's answer and the SBOM referrer.
        executable(self.stubs / "tools/sudo",
                   "#!/bin/sh\ncase \"$*\" in *push-immutable-image.sh*) "
                   f"echo {DIGEST} ;; *) cat >/dev/null ;; esac\n")
        referrers = json.dumps({"referrers": [
            {"artifactType": "application/vnd.syft+json", "digest": SBOM}]})
        # Like oras, it answers only for the image that was pushed.
        executable(self.stubs / "tools/oras",
                   f"#!/bin/sh\ncase \" $* \" in *\" {IMAGE}@{DIGEST} \"*) ;; *) exit 1 ;; esac\n"
                   f"[ \"$1\" != discover ] || echo '{referrers}'\n")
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

    def check_versions(self):
        """All places name one version, and it is the binary that was installed."""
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
        if len(set(named.values())) == 1:
            return []
        return [f"Cosign moves by hand, all places together; they differ: {named}"]

    def check_blob(self):
        """Sign and verify a local file through the installed wrapper."""
        data = self.dir / "file"
        data.write_text("snosi\n")
        legacy = "--new-bundle-format=false"
        sign = run([str(self.installed), "sign-blob", "--yes", "--key", "cosign.key", legacy,
                    "--use-signing-config=false", "--tlog-upload=false",
                    "--output-signature", "file.sig", "file"], self.dir, self.env)
        if sign.returncode:
            return [f"installed cosign cannot sign a file: {sign.stderr.strip()}"]

        def verify(key):
            return run([str(self.installed), "verify-blob", legacy, "--insecure-ignore-tlog=true",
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
        """Firn's exact argument list through the installed wrapper."""
        firn = ["verify", "--key", "cosign.pub", f"{IMAGE}@{DIGEST}"]
        errors = reaches_image("installed cosign verify", [str(self.installed), *firn],
                               self.dir, self.env)
        recorded = self.dir / "recorded-wrapper"
        executable(recorded, self.installed.read_text().replace(
            str(self.binary), str(self.stubs / "recorder/cosign")))
        env = {**self.env, "PATH": "/usr/bin:/bin"}
        errors += compare_call("installed cosign verify", [str(recorded), *firn], self.dir, env,
                               ["verify", "--new-bundle-format=false", *firn[1:]])
        errors += compare_call("installed cosign version", [str(recorded), "version"], self.dir,
                               env, ["version"])
        return errors

    def produce(self, script, taken):
        """Run a producing step; what it writes to GITHUB_OUTPUT and GITHUB_ENV."""
        outputs, environment = self.dir / "github-output", self.dir / "github-env"
        for path in (outputs, environment):
            path.write_text("")
        env = {**self.env, "IMAGE": IMAGE, "TAG": "tag", "SOURCE_TAG": "tag", "PROFILE": "img",
               "SBOM": str(self.dir / "sbom.json"), "GH_TOKEN": "x", "GHCR_USER": "x",
               "TMPDIR": str(self.dir), "RUNNER_TEMP": str(self.dir),
               "SNOSI_BOOTC_SECURE_SUITE": "forky", "GITHUB_OUTPUT": str(outputs),
               "GITHUB_ENV": str(environment), "GITHUB_STEP_SUMMARY": os.devnull,
               "STUB_LOG": str(self.dir / "produced-calls"), "STUB_STATUS": "0",
               "PATH": f"{self.stubs / 'tools'}:{self.stubs / 'recorder'}:/usr/bin:/bin", **taken}
        # sudo is stubbed, so the push script the step names never runs.
        if run(["bash", "-e", "-c", script], self.dir, env).returncode:
            return {}, {}
        return tuple(dict(re.findall(r"(?m)^([\w-]+)=(.*)$", path.read_text()))
                     for path in (outputs, environment))

    def check_step(self, label, script, digests, want, real):
        script = re.sub(r"\$\{\{.*?\}\}", "", script)
        command = ["bash", "-e", "-c", script]
        env = {**self.env, "IMAGE": IMAGE, **digests, "TAG": "tag",
               "GITHUB_ENV": str(self.dir / "github-env")}

        def path(cosign_dir):
            return f"{self.stubs / 'tools'}:{cosign_dir}:/usr/bin:/bin"

        errors = compare_call(label, command, self.dir,
                              {**env, "PATH": path(self.stubs / "recorder")}, want)
        if real:
            errors += reaches_image(label, command, self.dir,
                                    {**env, "PATH": path(self.binary.parent)})
        return errors

    def check_bad_digest(self, label, script, digests):
        """An empty or malformed digest fails the step before Cosign runs."""
        errors = []
        log = self.dir / "calls"
        skopeo = self.stubs / "bad/skopeo"
        for bad in ("", "sha256:", "sha256:" + "0" * 63, "sha256:" + "g" * 64, DIGEST + "0"):
            # The digest comes from the step's env, or from skopeo in the step.
            executable(skopeo, f"#!/bin/sh\necho '{bad}'\n")
            log.write_text("")
            env = {**self.env, "IMAGE": IMAGE, **{key: bad for key in digests}, "TAG": "tag",
                   "GITHUB_ENV": str(self.dir / "github-env"), "STUB_LOG": str(log),
                   "STUB_STATUS": "0",
                   "PATH": f"{skopeo.parent}:{self.stubs / 'recorder'}:/usr/bin:/bin"}
            done = run(["bash", "-e", "-c", script], self.dir, env)
            if not done.returncode or log.read_text():
                errors.append(f"{label}: digest '{bad}' does not fail the step before Cosign")
        return errors


def check_text(files):
    """Every Cosign call is a known one and says why it has the flag."""
    errors = []
    for name in sorted(set(MENTIONS) | set(files)):
        lines = files[name].splitlines()
        found = [i for i, line in enumerate(lines)
                 if CALL.search(line) and not line.lstrip().startswith("#")]
        if len(found) != MENTIONS.get(name, 0):
            errors.append(f"{name}: {len(found)} Cosign calls, expected {MENTIONS.get(name, 0)}")
        for i in found:
            if not any(line.lstrip().startswith(REASON) for line in lines[max(0, i - 2):i]):
                errors.append(f"{name}:{i + 1}: no '{REASON}...' line above the Cosign call")
    return errors


def check(sandbox, files, real=False):
    errors, variables = check_text(files), {}
    for name in (BUILD, FORKY, INSTALL):
        found, variables[name] = check_bindings(sandbox, name, files[name])
        errors += found
    for (name, step), want in STEPS.items():
        script = step_script(files[name], step)
        if script is None:
            errors.append(f"{name}: step '{step}' is missing, conditional or has no run block")
            continue
        label, digests = f"{name}: step '{step}'", variables[name].get(step, {})
        errors += sandbox.check_step(label, script, digests, want, real)
        errors += sandbox.check_bad_digest(label, script, digests)
    return errors


def self_test(sandbox, files):
    """The step check must fail for each lost flag and each call that no longer counts."""
    errors = []
    call = re.compile(r"(?m)^(          )(cosign (?:sign|verify) (?:.*\\\n)*.*)$")
    for name in (n for n in MENTIONS if n.endswith(".yml")):
        text = files[name]
        mutants = []
        for match in call.finditer(text):
            command = match.group(2)

            def mutant(how, new):
                mutants.append((how, text[:match.start(2)] + new + text[match.end(2):]))

            mutant("only printed", "echo " + command)
            mutant("only quoted", f"echo '{command}'")
            mutant("never reached", f"false && {command}")
            mutant("ignored", command + " || true")
            merged = re.sub(r"(--new-bundle-format=false) (--\S+)", r'"\1 \2"', command)
            if merged != command:
                mutant("with merged arguments", merged)
            for flag in ("--new-bundle-format=false", "--use-signing-config=false"):
                if flag in command:
                    lost = command.replace(f"{flag} ", "")
                    mutant(f"without {flag}", lost)
                    mutant(f"with {flag} commented", f"{lost} # {flag}")
        if not mutants:
            errors.append(f"self-test: no Cosign call found in {name}")
        for guard_line in re.findall(r'(?m)^ +\[\[ "\$\w+" =~ \^sha256:.*\n', text):
            mutants.append(("without a digest guard", text.replace(guard_line, "", 1)))
        for how, changed in mutants:
            if not check(sandbox, {**files, name: changed}):
                errors.append(f"self-test: {name} {how} passed")
    broken = []
    for name in (BUILD, FORKY):
        full = files[name]
        # Each env or with line, and each inline expression: renamed, and removed.
        for match in re.finditer(r"(?m)^ +(?:\w*DIGEST|subject-digest): \$\{\{.*\n|"
                                 r"\$\{\{ *steps\.[\w-]+\.outputs\.\w*digest *\}\}", full):
            found = match.group(0)
            renamed = re.sub(r"digest( *\}\})", r"digset\1", found)
            for new in (renamed, "") if found.endswith("\n") else (renamed,):
                broken.append((name, f"{found.strip()} -> {new.strip()}",
                               full[:match.start()] + new + full[match.end():]))
        # The producing steps: output renamed, never written, or another step id.
        for old, new in (('echo "digest=$DIGEST" >>', 'echo "digset=$DIGEST" >>'),
                         ('echo "sbom_digest=', 'false && echo "sbom_digest='),
                         ("        id: push\n", "        id: pushed\n")):
            broken.append((name, new.strip(), full.replace(old, new)))
    for old, new in (('echo "digest=$digest" >>', 'echo "digset=$digest" >>'),
                     ("DIGEST: ${{ steps.resolve.", "DIGEST: ${{ steps.resolved.")):
        broken.append((FORKY, new, files[FORKY].replace(old, new)))
    broken.append((INSTALL, "DIGEST not exported",
                   files[INSTALL].replace('echo "DIGEST=', 'echo "OTHER=')))
    for name, how, changed in broken:
        if changed == files[name] or not check_bindings(sandbox, name, changed)[0]:
            errors.append(f"self-test: {name} with {how} passed")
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
    if not any(line.lstrip().startswith(REASON) for line in (ROOT / WRAPPER).read_text().splitlines()):
        errors.append(f"{WRAPPER}: no '{REASON}...' line")
    with tempfile.TemporaryDirectory() as tmp:
        sandbox = Sandbox(tmp)
        unusable = sandbox.install() or sandbox.make_keys()
        if unusable:
            errors += unusable
        else:
            errors += sandbox.check_versions() + sandbox.check_blob() + sandbox.check_wrapper()
            errors += check(sandbox, files, real=True) + self_test(sandbox, files)

    for error in errors:
        print(f"FAIL: {error}", file=sys.stderr)
    if not errors:
        print("PASS: the pinned Cosign signs, verifies and refuses; "
              "every call keeps the legacy signature format")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
