import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('..', import.meta.url));
const script = join(repo, 'scripts/whats-new.mjs');
const version = '20261229120000';
const note = (text, heading = 'Fixed') => `### ${heading}\n- ${text}\n`;
const env = { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1',
  PATH: `${dirname(process.execPath)}:${process.env.PATH}` };

function tree(t) {
  const root = mkdtempSync(join(tmpdir(), 'whats-new-'));
  t.after(() => rmSync(root, { force: true, recursive: true }));
  const runGit = (date, ...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8',
    env: { ...env, GIT_AUTHOR_DATE: '2026-01-01T00:00:00Z', GIT_COMMITTER_DATE: date } }).trim();
  const git = (...args) => runGit('2026-12-29T00:00:00Z', ...args);
  const write = (file, text) => {
    file = join(root, file);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, text);
    return file;
  };
  const commit = (date, files) => {
    for (const [path, text] of Object.entries(files)) write(path, text);
    git('add', '-A');
    runGit(date, 'commit', '-qm', 'fixture');
    return git('rev-parse', 'HEAD');
  };
  git('init', '-qb', 'main');
  git('config', 'user.name', 'Fixture');
  git('config', 'user.email', 'fixture@example.test');
  write('.github/changelog.json', readFileSync(join(repo, '.github/changelog.json')));
  for (const file of ['changelog.mjs', 'whats-new.mjs']) {
    mkdirSync(join(root, 'scripts'), { recursive: true });
    copyFileSync(join(repo, 'scripts', file), join(root, 'scripts', file));
  }
  return { root, git, write, commit, runGit };
}

function render(root, command, ...args) {
  return execFileSync(process.execPath, [script, command, '--version', version, ...args],
    { cwd: root, encoding: 'utf8', env, stdio: ['ignore', 'pipe', 'pipe'] });
}

test('image files use first-parent merge time, stable bullet IDs, suite filtering and 90 days', (t) => {
  const { root, git, write, commit, runGit } = tree(t);
  commit('2026-09-30T11:59:59Z', { 'changelog.d/both/old-deadbeef.md': note('Too old.') });
  const backfill = commit('2026-09-30T12:00:00Z', { shared: 'A shipped change.' });
  git('checkout', '-qb', 'topic');
  commit('2026-10-01T12:00:00Z', { 'changelog.d/both/merged-aabbccdd.md': '### Fixed\n- One.\n- Two.\n' });
  git('checkout', '-q', 'main');
  runGit('2026-12-23T13:30:15+01:00', 'merge', '--no-ff', '-qm', 'land the note', 'topic');
  commit('2026-12-27T11:12:13Z', {
    'changelog.d/trixie/light-12345678.md': note('Trixie display fix.'),
    'changelog.d/forky/old-12345678.md': note('Forky navigation fix.'),
    'changelog.d/both/backfill-01010101.md': note('At the cutoff.'),
    'changelog.d/both/invalid-00000001.md': 'Not a fragment.\n',
    'changelog.d/backfill.json': JSON.stringify({ 'both/backfill-01010101.md': backfill }),
  });
  write('changelog.d/both/merged-aabbccdd.md', note('Uncommitted edit.'));
  const trixie = JSON.parse(render(root, 'image', '--suite', 'trixie'));
  assert.equal(trixie.image_id, 'snow');
  assert.deepEqual(trixie.notes.map(({ id, text, merged_at }) => [id, text, merged_at]), [
    ['trixie:12345678:1', 'Trixie display fix.', '2026-12-27T11:12:13.000Z'],
    ['both:aabbccdd:1', 'One.', '2026-12-23T12:30:15.000Z'],
    ['both:aabbccdd:2', 'Two.', '2026-12-23T12:30:15.000Z'],
    ['both:01010101:1', 'At the cutoff.', '2026-09-30T12:00:00.000Z'],
  ]);
  const image = join(root, 'output/snowfield');
  write('output/snowfield/usr/lib/os-release', `IMAGE_ID="snowfield"\nVERSION_CODENAME=forky\nIMAGE_VERSION="${version}"\n`);
  mkdirSync(join(image, 'usr/share'));
  execFileSync(join(repo, 'scripts/install-whats-new.sh'), ['snowfield', image],
    { cwd: root, env, stdio: ['ignore', 'pipe', 'pipe'] });
  const installed = join(image, 'usr/share/frostyard/snowfield.whats-new.json');
  assert.equal(statSync(installed).mode & 0o777, 0o644);
  const forky = JSON.parse(readFileSync(installed, 'utf8'));
  assert.equal(forky.image_id, 'snowfield');
  assert.equal(forky.suite, 'forky');
  assert.deepEqual(forky.notes.slice(1), trixie.notes.slice(1));
  assert.equal(forky.notes[0].id, 'forky:12345678:1');
  const floe = join(root, 'output/floe');
  execFileSync(join(repo, 'scripts/install-whats-new.sh'), ['floe', floe], { cwd: root, env });
  assert.equal(existsSync(floe), false);
});

test('release prints new sentences, then key packages, then the full diff; its JSON retains the rolling history', (t) => {
  const { root, git, write, commit } = tree(t);
  commit('2026-12-22T00:00:00Z', { 'changelog.d/both/previous-22222222.md': note('Already announced.') });
  git('tag', '2026-12-22.1');
  commit('2026-12-27T00:00:00Z', {
    'changelog.d/trixie/security-33333333.md': note('This is a <test> sentence.', 'Security'),
    'changelog.d/forky/navigation-44444444.md': note('A Forky change.'),
  });
  const diff = 'Comparing images\n\n### Changed\n| | Package | Previous | New |\n| --- | --- | --- | --- |\n'
    + '| 🔄 | frostyard-chairlift | 1 | 2 |\n| 🔄 | other-package | 2 | 3 |\n';
  const packages = write('packages.md', diff);
  const json = join(root, 'snow.whats-new.json');
  const markdown = render(root, 'release', '--base', '2026-12-22.1', '--packages', packages, '--json-output', json);
  const [visible, folded] = markdown.split('<details>');
  assert.match(visible, /Trixie only · Security:\*\* This is a &lt;test&gt; sentence\./);
  assert.match(visible, /Forky only:\*\* A Forky change\./);
  assert.ok(visible.indexOf('A Forky change.') < visible.indexOf('Key package changes'));
  assert.match(visible, /frostyard-chairlift/);
  assert.doesNotMatch(visible, /other-package|Already announced/);
  assert.ok(folded.includes(diff.trim()));
  assert.match(folded, /<!-- snow-tag: 20261229120000 -->/);
  assert.deepEqual(JSON.parse(readFileSync(json, 'utf8')).notes.map(({ suite }) => suite), ['forky', 'trixie', 'both']);
  git('tag', '2026-12-28.1');
  write('packages.md', 'Comparing images\n\nNo package changes.\n');
  assert.match(render(root, 'release', '--base', '2026-12-28.1', '--packages', packages, '--json-output', json),
    /No new notes for this build\.[\s\S]*No key package changes\.[\s\S]*<details>[\s\S]*No package changes\./);
});

test('a shallow checkout cannot produce a misleading empty history', (t) => {
  const { root, git, commit } = tree(t);
  commit('2026-12-22T00:00:00Z', {});
  git('clone', '-q', '--depth=1', `file://${root}`, 'shallow');
  const result = spawnSync(process.execPath, [script, 'image', '--suite', 'trixie'],
    { cwd: join(root, 'shallow'), env, encoding: 'utf8' });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /full Git checkout/);
  assert.equal(result.stdout, '');
});

test('the advisory checker asks for the matching suite and ignores non-image paths', (t) => {
  const { root, commit } = tree(t);
  const base = commit('2026-12-24T00:00:00Z', {});
  commit('2026-12-28T00:00:00Z', {
    'shared/suite/forky/snow-tree/example': 'Forky payload',
    'shared/suite/forky/floe-tree/example': 'not Snow',
    'shared/suite/forky/known-gaps.tsv': 'not payload',
    'shared/suite/trixie/snow-tree/example': 'Trixie payload',
    'shared/snow/tree/example': 'shared payload',
    'shared/snow/tests/example': 'not payload',
    'shared/snow/README.md': 'not payload',
    'flatpaks/snow.json': '{}',
    'mkosi.images/podman/example': 'add-on payload',
    'mkosi.profiles/firn-installer/example': 'installer payload',
    'changelog.d/forky/example-55555555.md': note('A Forky change.'),
  });
  const args = [join(repo, 'scripts/changelog.mjs'), 'check', '--base', base, '--event', 'pull_request', '--json'];
  const check = (labels) => JSON.parse(execFileSync(process.execPath, [...args, '--labels-json', JSON.stringify(labels)],
    { cwd: root, encoding: 'utf8', env }));
  assert.deepEqual(check([]).streams.map(({ name, presence, in_scope }) => [name, presence, in_scope]), [
    ['both', 'missing', ['flatpaks/snow.json', 'shared/snow/tree/example']],
    ['trixie', 'missing', ['shared/suite/trixie/snow-tree/example']],
    ['forky', 'present', ['shared/suite/forky/snow-tree/example']],
  ]);
  assert.deepEqual(check(['no-changelog']).streams.map(({ presence }) => presence), ['exempt', 'exempt', 'present']);
});
