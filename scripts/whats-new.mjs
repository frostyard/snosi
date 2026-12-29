#!/usr/bin/env node
// Use the same validated fragments for the image file and the GitHub release.
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { basename } from 'node:path';
import { parseArgs } from 'node:util';
import { checkFragments, comparePaths, escapeTerminal, globToRegExp, loadManifest, validateFragment } from './changelog.mjs';

const days90 = 90 * 24 * 60 * 60 * 1000;
const keyPackages = [
  'linux-image-*', 'gnome-shell', 'mutter', 'systemd', 'libgl1-mesa-dri', 'mesa-vulkan-drivers',
  'firmware-amd-graphics', 'firmware-intel-graphics', 'firmware-iwlwifi', 'firmware-misc-nonfree',
  'openssl', 'sudo', 'libwebkit2gtk-*', 'libwebkitgtk-*', 'frostyard-chairlift', 'frostyard-updex',
];

function git(...args) {
  return execFileSync('git', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
}

function commit(ref) {
  return git('rev-parse', '--verify', '--end-of-options', `${ref}^{commit}`).trim();
}

function timestamp(version) {
  if (version === undefined) return Date.now();
  const match = /^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)$/.exec(version);
  if (!match) throw new Error('expected a UTC image version (YYYYMMDDhhmmss)');
  const [, y, m, d, h, min, s] = match;
  const iso = `${y}-${m}-${d}T${h}:${min}:${s}.000Z`;
  const date = new Date(iso);
  if (!Number.isFinite(+date) || date.toISOString() !== iso) throw new Error(`invalid image version ${version}`);
  return +date;
}

function collect(imageId, suite, end, asOf) {
  if (git('rev-parse', '--is-shallow-repository').trim() !== 'false') {
    throw new Error("What's new requires a full Git checkout (fetch-depth: 0)");
  }
  const manifest = loadManifest('.github/changelog.json');
  manifest.streams = manifest.streams.filter(({ name }) => suite === 'all' || name === 'both' || name === suite);
  const result = checkFragments({ root: process.cwd(), manifest, base: end, head: end, labels: null, event: 'local' });
  // Finding a malformed note is advisory here too: skip that file, not the image.
  const invalid = new Set(result.diagnostics.map(({ path, message }) => {
    console.error(escapeTerminal(`Skipping ${path}: ${message}`));
    return path;
  }));
  const backfillPath = 'changelog.d/backfill.json';
  const backfill = git('ls-tree', '--name-only', end, '--', backfillPath).trim()
    ? JSON.parse(git('show', `${end}:${backfillPath}`)) : {};
  const entries = [];
  for (const stream of result.streams) {
    for (const path of stream.fragments) {
      if (invalid.has(path)) continue;
      const original = backfill[path.slice('changelog.d/'.length)];
      let mergedAt;
      if (original !== undefined) {
        if (!/^[0-9a-f]{40}$/.test(original)) throw new Error(`invalid backfill commit for ${path}`);
        git('merge-base', '--is-ancestor', original, end);
        mergedAt = git('show', '-s', '--format=%ct', original).trim();
      } else {
        // A squash or a first-parent merge is the time this note reached main,
        // not its author date or a commit timestamp on a side branch.
        mergedAt = git('log', '-1', '--format=%ct', '--first-parent', '--diff-merges=first-parent',
          '--diff-filter=A', '--no-renames', '--no-patch', end, '--', path).trim();
      }
      if (!/^\d+$/.test(mergedAt)) throw new Error(`could not find when ${path} landed`);
      const merged = Number(mergedAt) * 1000;
      if (merged < asOf - days90 || merged > asOf) continue;
      const suffix = basename(path).slice(-11, -3);
      const { groups } = validateFragment(path, git('show', `${end}:${path}`));
      let index = 0;
      for (const { heading, bullets } of groups) {
        for (const text of bullets) {
          entries.push({ path, note: {
            id: `${stream.name}:${suffix}:${++index}`,
            merged_at: new Date(merged).toISOString(),
            suite: stream.name,
            category: heading,
            text,
          } });
        }
      }
    }
  }
  // Stable sort keeps the bullet order within a fragment.
  entries.sort((a, b) => comparePaths(b.note.merged_at, a.note.merged_at) || comparePaths(a.path, b.path));
  return {
    entries,
    json: { schema_version: 1, image_id: imageId, suite, key_packages: keyPackages, notes: entries.map(({ note }) => note) },
  };
}

function plainMarkdown(text) {
  // The fragment's single-line bullet is text, not release-page markup.
  return text.replace(/[&<>]/g, (char) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[char])
    .replace(/[\\`*_\[\]~!]/g, '\\$&');
}

function releaseText(notes, packages, version) {
  const lines = ['## What’s new', ''];
  for (const { suite, category, text } of notes) {
    const labels = [suite === 'both' ? '' : `${suite === 'forky' ? 'Forky' : 'Trixie'} only`, category === 'Security' ? 'Security' : ''].filter(Boolean);
    lines.push(`- ${labels.length ? `**${labels.join(' · ')}:** ` : ''}${plainMarkdown(text)}`);
  }
  if (!notes.length) lines.push('No new notes for this build.');

  // Keep the complete SBOM diff from the pinned changelog-generator action.
  // Its only data rows are the added, changed and removed package tables.
  const blocks = packages.trim().split(/\r?\n\r?\n/);
  const patterns = keyPackages.map(globToRegExp);
  const keyTables = [];
  for (const block of blocks) {
    const [heading, header, separator, ...rows] = block.split(/\r?\n/);
    if (!/^### (Added|Changed|Removed)$/.test(heading)) continue;
    const keys = rows.filter((row) => patterns.some((pattern) => pattern.test(row.split('|')[2]?.trim() ?? '')));
    if (keys.length) keyTables.push([heading, header, separator, ...keys].join('\n'));
  }
  lines.push('', '## Key package changes (Trixie)', '');
  lines.push(keyTables.length ? keyTables.join('\n\n') : 'No key package changes.');
  lines.push('', '<details>', '<summary>Full package changes (Trixie)</summary>', '',
    packages.trim(), '', '</details>', '', `<!-- snow-tag: ${version} -->`, '');
  return lines.join('\n');
}

try {
  const { values, positionals } = parseArgs({ allowPositionals: true, options: {
    image: { type: 'string', default: 'snow' }, suite: { type: 'string' },
    version: { type: 'string' }, base: { type: 'string' }, packages: { type: 'string' },
    'json-output': { type: 'string' },
  } });
  const [command] = positionals;
  const end = commit('HEAD');
  const asOf = timestamp(values.version);
  if (positionals.length === 1 && command === 'image' && ['snow', 'snowfield'].includes(values.image)
      && ['trixie', 'forky'].includes(values.suite)) {
    console.log(JSON.stringify(collect(values.image, values.suite, end, asOf).json, null, 2));
  } else if (positionals.length === 1 && command === 'release' && /^\d{4}-\d\d-\d\d\.\d+$/.test(values.base || '')
      && values.packages && values.version && values['json-output']) {
    const { entries, json } = collect('snow', 'all', end, asOf);
    const base = commit(`refs/tags/${values.base}`);
    git('merge-base', '--is-ancestor', base, end);
    const oldPaths = new Set(git('ls-tree', '-r', '--name-only', '-z', base, '--', 'changelog.d').split('\0'));
    const notes = entries.filter(({ path }) => !oldPaths.has(path)).map(({ note }) => note);
    const markdown = releaseText(notes, readFileSync(values.packages, 'utf8'), values.version);
    writeFileSync(values['json-output'], `${JSON.stringify(json, null, 2)}\n`);
    process.stdout.write(markdown);
  } else {
    throw new Error('usage: whats-new.mjs image --image snow|snowfield --suite trixie|forky [--version YYYYMMDDhhmmss]\n'
      + '       whats-new.mjs release --base YYYY-MM-DD.N --version YYYYMMDDhhmmss --packages DIFF_MD --json-output JSON');
  }
} catch (error) {
  console.error(`whats-new: ${escapeTerminal(error.message)}`);
  process.exitCode = 1;
}
