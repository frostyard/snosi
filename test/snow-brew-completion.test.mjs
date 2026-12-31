// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

const hook = readFileSync(new URL(
  "../shared/snow/tree/etc/bash_completion.d/snow-brew.sh", import.meta.url), "utf8");

function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), "snow-brew-completion-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const put = (path, text, executable = false) => writeFileSync(join(home, path), text,
    { mode: executable ? 0o755 : 0o644 });
  const framework = join(home, "bash_completion");
  put("hook", hook.replaceAll("/home/linuxbrew/.linuxbrew", home)
    .replaceAll("/usr/share/bash-completion/bash_completion", framework));
  mkdirSync(join(home, "bin"));
  mkdirSync(join(home, "etc/bash_completion.d"), { recursive: true });
  put("bin/lazygit", "#!/bin/sh\nexit 0\n", true);
  put("etc/bash_completion.d/lazygit", 'echo legacy-loaded\ncomplete -W --legacy -- lazygit\n');
  // Model only the 2.16 loader's entry points; the real package and Readline
  // are exercised separately in a Debian PTY, not by this unit fixture.
  put("bash_completion", `
    _comp_load() {
      [[ $1 == -- ]] || return 2
      [[ $2 == lazygit && $TEST_USER_LOADER == yes ]] || return 1
      complete -W --personal -- lazygit
    }
    _comp_complete_load() { echo "stock-default:$1"; }
    complete -W --debian -- ls grep
    complete -D -F _comp_complete_load
    . "$HOME/hook"
  `);
  const run = (commands, interactive = true) => {
    const result = spawnSync("bash", ["--noprofile", "--norc", interactive ? "-ic" : "-c", commands], {
      encoding: "utf8", env: { HOME: home, PATH: `${home}/bin:/usr/bin:/bin`, TERM: "dumb" },
    });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
    // CI has no controlling TTY. Ignore Bash's standard job-control notices.
    assert.equal(result.stderr.replace(/^bash: (?:cannot set terminal process group .*|no job control in this shell)\n/gm, ""), "");
    return result.stdout;
  };
  return { put, run };
}

test("Brew completion stays inactive without Brew, noninteractively, and as root", (t) => {
  const { put, run } = fixture(t);
  const check = '. "$HOME/hook"; ! declare -F _snow_brew_complete >/dev/null && ! complete -p -D 2>/dev/null';
  assert.equal(run(check), ""); // No Brew.
  put("bin/brew", "#!/bin/sh\nexit 1\n", true);
  assert.equal(run(check, false), "");
  if (process.getuid() === 0) assert.equal(run(check), "");
});

test("Brew's legacy directory is lazy and falls behind user completions", { skip: process.getuid() === 0 }, (t) => {
  const { put, run } = fixture(t);
  put("bin/brew", "#!/bin/sh\necho 'unexpected brew invocation'\n", true);
  assert.equal(run('. "$HOME/hook"; complete -p -D'),
    "complete -o bashdefault -o default -F _snow_brew_bootstrap_completion -D\n");
  assert.equal(run(`
    . "$HOME/hook"
    _snow_brew_bootstrap_completion lazygit '' lazygit
    [[ $? == 124 ]] || exit 1
    complete -p lazygit
  `), "legacy-loaded\ncomplete -W '--legacy' lazygit\n");
  assert.equal(run(`
    . "$HOME/bash_completion"
    TEST_USER_LOADER=yes
    _snow_brew_complete lazygit '' lazygit
    [[ $? == 124 ]] || exit 1
    complete -p lazygit
    _snow_brew_complete grep '' grep
  `), "complete -W '--personal' lazygit\nstock-default:grep\n");
  assert.equal(run(`
    complete -D -W personal-default
    . "$HOME/hook"
    complete -p -D
  `), "complete -W 'personal-default' -D\n");
});

test("lazy bootstrap preserves completions registered before the framework loads", { skip: process.getuid() === 0 }, (t) => {
  const { put, run } = fixture(t);
  put("bin/brew", "#!/bin/sh\nexit 1\n", true);
  assert.equal(run(`
    . "$HOME/hook"
    # A non-login .bashrc registers its own completions without the framework.
    _my_ls() { COMPREPLY=(--personal-ls); }
    complete -o filenames -F _my_ls ls
    complete -W $'--personal-grep\\n--second' grep
    before=$(complete -p ls grep)
    _snow_brew_bootstrap_completion lazygit '' lazygit
    [[ $? == 124 ]] || exit 1
    [[ $(complete -p ls grep) == "$before" ]] || {
      printf 'Before:\\n%s\\nAfter:\\n' "$before" >&2
      complete -p ls grep >&2
      exit 1
    }
    complete -p lazygit
    complete -p -D
  `), "legacy-loaded\ncomplete -W '--legacy' lazygit\ncomplete -F _snow_brew_complete -D\n");
});
