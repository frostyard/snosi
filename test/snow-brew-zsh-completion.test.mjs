import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

const installer = "shared/snow/scripts/postinstall/brew-zsh-completion.chroot";
const read = path => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");
const zsh = spawnSync("zsh", ["--version"]).status === 0;
const ownerSkip = !zsh ? "zsh is not installed" : process.getuid() === 0 ? "requires non-root" : false;

function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), "snow-brew-zsh-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const brewHome = join(home, "linuxbrew");
  const prefix = join(brewHome, ".linuxbrew");
  const site = join(prefix, "share/zsh/site-functions");
  const rc = join(home, "zshenv");
  const env = { HOME: home, PATH: process.env.PATH, TERM: "dumb", ZDOTDIR: home, SITE: site, RC: rc };
  const installerText = read(installer)
    .replace("rc=/etc/zsh/zshenv", 'rc="$RC"')
    .replaceAll("/home/linuxbrew", '$HOME/linuxbrew');
  writeFileSync(rc, "# Packaged defaults\n");
  for (let i = 0; i < 2; i++) {
    const result = spawnSync("bash", ["--noprofile", "--norc", "-c", installerText], { env, encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
  }
  assert.match(readFileSync(rc, "utf8"), /^# Packaged defaults\n/);
  assert.equal(readFileSync(rc, "utf8").match(/^# Snow Homebrew Zsh completion$/gm)?.length, 1);
  return {
    site,
    installBrew() {
      mkdirSync(site, { recursive: true });
      mkdirSync(join(prefix, "bin"));
      mkdirSync(join(prefix, "Homebrew/completions/zsh"), { recursive: true });
      writeFileSync(join(prefix, "bin/brew"), "#!/bin/sh\necho 'unexpected brew invocation' >&2\nexit 1\n", { mode: 0o755 });
      writeFileSync(join(prefix, "Homebrew/completions/zsh/_snow_fixture"), "#compdef brew-fixture\n_arguments '1: :((upgrade))'\n");
      symlinkSync("../../../Homebrew/completions/zsh/_snow_fixture", join(site, "_snow_fixture"));
    },
    run(script, flags = "-fi") {
      // Model default startup options when sourcing the fragment directly.
      const result = spawnSync("zsh", [flags, "-c", `setopt rcs globalrcs\n${script}`], { env, encoding: "utf8" });
      assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
      assert.equal(result.stderr, "");
    },
  };
}

const absent = '. "$RC"; (( ! ${fpath[(Ie)$SITE]} ))';

test("Snow composes the post-dpkg Zsh hook and preserves the packaged startup file", t => {
  assert.ok(read("shared/composition/snow/mkosi.conf").split("\n").includes(`PostInstallationScripts=%D/${installer}`));
  fixture(t);
});

test("only the owner's interactive Zsh adds the path; it leaves initialization to the user", { skip: ownerSkip }, t => {
  const { installBrew, run } = fixture(t);
  run(absent); // No Homebrew.
  installBrew();
  run(absent, "-f"); // Noninteractive.
  run(`unsetopt rcs; ${absent}`);
  run(`unsetopt globalrcs; ${absent}`);
  run(`
    . "$RC"
    . "$RC"
    (( \${fpath[(Ie)$SITE]} && ! $+functions[compdef] )) || exit 1
    (( \${fpath[(ie)$SITE]} == \${fpath[(Ie)$SITE]} )) || exit 1
    # Test completion discovery, not the CI runner’s system-directory permissions.
    autoload -Uz compinit
    compinit -u -D
    [[ \${_comps[brew-fixture]} == _snow_fixture ]]
  `);
});

test("Zsh skips a completion directory owned by another account", { skip: ownerSkip }, t => {
  const { site, installBrew, run } = fixture(t);
  installBrew();
  // A foreign-owned target models a different owner without needing chown.
  assert.notEqual(statSync("/dev").uid, process.getuid());
  rmSync(site, { recursive: true });
  symlinkSync("/dev", site);
  run(absent);
});

test("root does not add the path even for a matching owner", { skip: !zsh || process.getuid() !== 0 }, t => {
  const { installBrew, run } = fixture(t);
  installBrew();
  run(absent);
});
