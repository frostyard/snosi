import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync, lstatSync } from 'node:fs';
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
