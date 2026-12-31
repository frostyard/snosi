import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, lstatSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const tree = new URL('../shared/snow/tree/', import.meta.url);
const ids = ['10-starship', '20-bat', '25-eza', '30-zoxide', '40-fzf', '85-direnv', '90-atuin'];
const files = new URL('usr/share/snow/shell/', tree);
for (const shell of ['bash', 'zsh', 'fish']) {
  test(`Snow ships only the ordered, opt-in ${shell} snippets`, () => {
    const dir = new URL(`${shell}/`, files);
    assert.deepEqual(readdirSync(dir).sort(), [...ids, 'load'].map(id => `${id}.${shell}`));
    for (const id of [...ids, 'load']) {
      const path = new URL(`${id}.${shell}`, dir);
      assert.ok(lstatSync(path).isFile(), `${path} must be a shipped file, not a link`);
      if (shell === 'bash') execFileSync('bash', ['-n', fileURLToPath(path)]);
    }
    const load = readFileSync(new URL(`load.${shell}`, dir), 'utf8');
    assert.ok(load.includes(ids.join(' ')));
    assert.ok(load.includes(`/usr/share/snow/shell/${shell}/`));
    assert.match(load, /\/usr\/bin\/readlink/);
    assert.match(load, shell === 'fish' ? /status is-interactive/ : /EUID != 0/);
    assert.doesNotMatch(load, /\b(eval|sudo|pkexec)\b/);
  });
}

const zshProbe = spawnSync('sh', ['-c', 'command -v zsh'], { encoding: 'utf8' });
const zsh = zshProbe.status === 0 ? zshProbe.stdout.trim() : '';
const zshSkip = zsh ? false : 'zsh is not installed';

function withZshStubs(run) {
  const dir = mkdtempSync(join(tmpdir(), 'snow-shell-zsh-'));
  const stubs = join(dir, 'stubs');
  mkdirSync(stubs);
  for (const [name, body] of [
    ['zoxide', 'printf "__snow_test_zoxide=loaded\\n"'],
    ['bat', 'exit 0'],
    ['eza', 'exit 0'],
  ]) {
    const path = join(stubs, name);
    writeFileSync(path, `#!/bin/sh\n${body}\n`);
    chmodSync(path, 0o755);
  }
  try {
    run(dir, stubs);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function runZsh(dir, stubs, script) {
  const path = join(dir, 'run.zsh');
  writeFileSync(path, script);
  const result = spawnSync(zsh, ['-f', path], {
    encoding: 'utf8',
    env: { ...process.env, HOME: dir, ZDOTDIR: dir, PATH: `${stubs}:/usr/bin:/bin` },
  });
  assert.equal(result.error, undefined);
  assert.equal(result.status, 0, result.stderr);
  return result;
}

const zshDir = new URL('usr/share/snow/shell/zsh/', tree);
const globalAliasValues = ['|', '&& (', ';', '>', 'two words'];

for (const [id, word] of [['30-zoxide', 'z'], ['30-zoxide', 'zi'], ['20-bat', 'cat'], ['25-eza', 'ls']]) {
  test(`Snow's Zsh ${id} snippet tolerates a user's global ${word} alias`, { skip: zshSkip }, () => {
    const snippet = fileURLToPath(new URL(`${id}.zsh`, zshDir)).replaceAll("'", "'\\''");
    withZshStubs((dir, stubs) => {
      for (const value of globalAliasValues) {
        const result = runZsh(dir, stubs, `alias -g ${word}='${value}'
source '${snippet}'
print -r -- "source-rc:$?"
print -r -- "value:\${galiases[${word}]-missing}"
print -r -- "regular:\${aliases[${word}]-missing}"
print -r -- "zoxide:\${__snow_test_zoxide-missing}"
`);
        const lines = result.stdout.trim().split('\n');
        assert.equal(result.stderr, '', `unexpected error with ${word}='${value}'`);
        assert.ok(lines.includes('source-rc:0'), `source failed with ${word}='${value}'`);
        assert.ok(lines.includes(`value:${value}`), `${word} alias changed to ${lines.join(' | ')}`);
        assert.ok(lines.includes('regular:missing'), `created an alias for ${word}`);
        assert.ok(lines.includes('zoxide:missing'), `loaded zoxide over ${word}='${value}'`);
      }
    });
  });
}

test("Snow's Zsh snippets load their tools when no alias is set", { skip: zshSkip }, () => {
  withZshStubs((dir, stubs) => {
    for (const [id, word, regular, zoxide] of [
      ['30-zoxide', 'z', 'missing', 'loaded'],
      ['20-bat', 'cat', 'bat', 'missing'],
      ['25-eza', 'ls', 'eza', 'missing'],
    ]) {
      const snippet = fileURLToPath(new URL(`${id}.zsh`, zshDir)).replaceAll("'", "'\\''");
      const result = runZsh(dir, stubs, `source '${snippet}'
print -r -- "source-rc:$?"
print -r -- "regular:\${aliases[${word}]-missing}"
print -r -- "zoxide:\${__snow_test_zoxide-missing}"
`);
      const lines = result.stdout.trim().split('\n');
      assert.equal(result.stderr, '', `unexpected error from ${id}`);
      assert.ok(lines.includes('source-rc:0'), `${id} source failed`);
      assert.ok(lines.includes(`regular:${regular}`), `${id} alias was ${lines.join(' | ')}`);
      assert.ok(lines.includes(`zoxide:${zoxide}`), `${id} zoxide was ${lines.join(' | ')}`);
    }
  });
});
