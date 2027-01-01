// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const libexec = fileURLToPath(new URL('../shared/snow/tree/usr/libexec/', import.meta.url));
const apps = [
  ['bazaar-helper', 'io.github.kolunmi.Bazaar', 'Bazaar'],
  ['distroshelf-helper', 'com.ranfdev.DistroShelf', 'DistroShelf'],
];
const args = ['https://example.test/flatpak?from=snow&app=1', '/tmp/app info.flatpakref'];

function launch(t, helper, app, { user = false, system = false, otherUser = false, state = 'success' } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'snow-flatpak-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const userData = join(dir, 'current-user');
  const otherData = join(dir, 'other-user');
  mkdirSync(userData);
  mkdirSync(otherData);
  const listing = (installed) => `${installed ? app : `${app}.Similar`}\n`;
  writeFileSync(join(userData, 'apps'), listing(user));
  writeFileSync(join(otherData, 'apps'), listing(otherUser));
  writeFileSync(join(dir, 'system-apps'), listing(system));
  writeFileSync(join(dir, 'flatpak'), `#!/bin/bash
case "$1" in
  list)
    case "$2" in
      --user) cat "$XDG_DATA_HOME/apps" ;;
      --system) cat "$DIR/system-apps" ;;
      *) exit 99 ;;
    esac ;;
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
    env: { ...process.env, PATH: `${dir}:${process.env.PATH}`, STATE: state, DIR: dir, XDG_DATA_HOME: userData },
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
    assert.deepEqual(launch(t, helper, app), {
      code: 0, events: [progress, install, 'closed', ...run],
    });
  });
  test(`${name} installs system-wide if only another account has it`, (t) => {
    assert.deepEqual(launch(t, helper, app, { otherUser: true }), {
      code: 0, events: [progress, install, 'closed', ...run],
    });
  });
  test(`${name} reports failure without opening`, (t) => {
    assert.deepEqual(launch(t, helper, app, { state: 'failure' }), {
      code: 1, events: [progress, install, 'closed', `--error --text=Could not install ${name}.`],
    });
  });
  for (const [scope, options] of [
    ['the current account only', { user: true }],
    ['everyone only', { system: true }],
    ['both', { user: true, system: true }],
  ]) {
    test(`${name} opens directly if installed for ${scope}`, (t) => {
      assert.deepEqual(launch(t, helper, app, options), { code: 0, events: run });
    });
  }
  test(`${name} still opens after a successful install if the dialog exits early`, (t) => {
    assert.deepEqual(launch(t, helper, app, { state: 'dismissed' }), { code: 0, events: [progress, install, ...run] });
  });
}
