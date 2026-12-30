import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';

const catalog = new URL('../shared/snow/tree/usr/share/snow/bundles/', import.meta.url);

test('Snow bundles README uses the on-screen app name', () => {
  const readme = readFileSync(new URL('README.txt', catalog), 'utf8');
  assert.match(readme, /\bSnow Manager\b/);
  assert.doesNotMatch(readme, /\bChairLift\b/i);
});

test('Snow bundles use the plain Brewfile format ChairLift can read', () => {
  const files = readdirSync(catalog, { withFileTypes: true })
    .filter(file => file.name.endsWith('.Brewfile'));
  const names = files.map(file => file.name);
  assert.ok(names.includes('fonts.Brewfile'), 'retain the fonts bundle');
  assert.ok(names.some(name => name !== 'fonts.Brewfile'), 'ship CLI bundles');
  assert.ok(!names.includes('cli.Brewfile'), 'do not offer the old catch-all');

  const owners = new Map();
  for (const file of files) {
    assert.ok(file.isFile(), `expected a regular file: ${file.name}`);
    const [first, ...lines] = readFileSync(new URL(file.name, catalog), 'utf8').trimEnd().split('\n');
    assert.match(first, /^# \S/, `missing description: ${file.name}`);
    const directive = file.name === 'fonts.Brewfile' ? 'cask' : 'brew';
    const entry = new RegExp(`^${directive} "([a-z0-9][a-z0-9+_.@-]*)"$`);
    let count = 0;
    for (const line of lines) {
      if (/^\s*(#.*)?$/.test(line)) continue;
      const match = entry.exec(line);
      assert.ok(match, `${file.name}: expected a plain, unqualified ${directive} entry, got ${line}`);
      const name = match[1];
      assert.ok(!owners.has(name), `${name} in both ${file.name} and ${owners.get(name)}`);
      owners.set(name, file.name);
      count++;
    }
    assert.ok(count, `${file.name} has no packages`);
  }
});
