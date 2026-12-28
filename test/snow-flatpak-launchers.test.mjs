// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const libexec = fileURLToPath(new URL('../shared/snow/tree/usr/libexec/', import.meta.url));
const apps = [
  ['bazaar-helper', 'io.github.kolunmi.Bazaar', 'Bazaar'],
  ['distroshelf-helper', 'com.ranfdev.DistroShelf', 'DistroShelf'],
];
const args = ['--example', 'argument with spaces'];

function launch(t, helper, app, state) {
  const dir = mkdtempSync(join(tmpdir(), 'snow-flatpak-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, 'flatpak'), `#!/bin/bash
case "$1" in
  list) if [[ "$STATE" == installed ]]; then echo "$APP"; else echo "$APP.Similar"; fi ;;
  install)
    # A blocking install needs a dialog before it can finish.
    for (( i=0; i<100; i++ )); do
      [[ ! -f "$DIR/dialog-started" ]] || break
      sleep .01
    done
    [[ -f "$DIR/dialog-started" ]] || exit 98
    printf '%s\n' "$*" >> "$DIR/events"
    [[ "$STATE" != failure ]] ;;
  run) printf '%s\n' run "\${@:2}" >> "$DIR/events" ;;
  *) exit 99 ;;
esac
`, { mode: 0o755 });
  writeFileSync(join(dir, 'zenity'), `#!/bin/bash
printf '%s\n' "$*" >> "$DIR/events"
if [[ "$1" == --progress ]]; then
  touch "$DIR/dialog-started"
  if [[ "$STATE" == dismissed ]]; then exit 1; fi
  cat >/dev/null
  echo closed >> "$DIR/events"
fi
`, { mode: 0o755 });
  const events = join(dir, 'events');
  writeFileSync(events, '');
  const result = spawnSync(join(libexec, helper), args, {
    env: { ...process.env, PATH: `${dir}:${process.env.PATH}`, STATE: state, APP: app, DIR: dir },
    timeout: 5000,
    encoding: 'utf8',
  });
  assert.ifError(result.error);
  return { code: result.status, events: readFileSync(events, 'utf8').trimEnd().split('\n') };
}

for (const [helper, app, name] of apps) {
  const progress = `--progress --pulsate --no-cancel --auto-close --text=Installing ${name}…`;
  const install = `install --system -y ${app}`;
  const run = ['run', app, ...args];
  test(`${name} presents progress before install completes, then opens`, (t) => {
    assert.deepEqual(launch(t, helper, app, 'success'), {
      code: 0, events: [progress, install, 'closed', ...run],
    });
  });
  test(`${name} reports failure without opening`, (t) => {
    assert.deepEqual(launch(t, helper, app, 'failure'), {
      code: 1, events: [progress, install, 'closed', `--error --text=Could not install ${name}.`],
    });
  });
  test(`${name} opens directly if already installed`, (t) => {
    assert.deepEqual(launch(t, helper, app, 'installed'), { code: 0, events: run });
  });
  test(`${name} still opens after a successful install if the dialog exits early`, (t) => {
    assert.deepEqual(launch(t, helper, app, 'dismissed'), { code: 0, events: [progress, install, ...run] });
  });
}
