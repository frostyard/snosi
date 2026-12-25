// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, readlinkSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import test from 'node:test';
import {fileURLToPath} from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const image = join(root, 'mkosi.images/pods');
const uuid = 'pods@superwhisper.com';
const metadata = join(root, 'mkosi.images/base/mkosi.extra/usr/lib/sysupdate.pods.d');
const read = file => readFileSync(file, 'utf8');

test('Pods is opt-in on Snow and Snowfield and uses signed sysupdate', () => {
  assert.match(read(join(metadata, 'pods.feature')), /^Enabled=false$/m);
  assert.match(read(join(metadata, 'pods.feature')), /^X-Snosi-Products=snow,snowfield$/m);
  const transfer = read(join(metadata, 'pods.transfer'));
  assert.match(transfer, /^Features=pods$/m);
  assert.match(transfer, /^Verify=true$/m);
  assert.match(transfer, /^CurrentSymlink=pods.raw$/m);
});

test('Pods build checks both proofs and installs only runtime files', {skip: process.arch !== 'x64'}, t => {
  const work = mkdtempSync(join(tmpdir(), 'snosi-pods-'));
  t.after(() => rmSync(work, {recursive: true, force: true}));
  const version = '1.2.3';
  const release = `pods-linux-x86_64-${version}`;
  const url = `https://example.invalid/${release}.tar.zst`;
  const archive = join(work, 'archive.tar');
  const deb = join(work, 'out/org.frostyard.pods/pods.deb');
  const put = (file, text, mode) => {
    mkdirSync(dirname(file), {recursive: true});
    writeFileSync(file, text, {mode});
  };
  const fixture = (file, text = 'fixture\n') => put(join(work, release, file), text);
  const unit = '[Unit]\nAfter=graphical-session.target\nPartOf=graphical-session.target\n[Service]\nExecStart=/usr/bin/pods daemon\n';
  fixture('VERSION', `${version}\n`);
  fixture('package/podsd.service', unit);
  fixture('systemd/podsd.service', 'wrong unit\n');
  fixture('bin/pods', '#!/bin/bash\nexit 99\n');
  for (const forbidden of ['install.sh', 'package/setup-user', 'plugin/Panel.qml', 'plasma-widget/metadata.json']) {
    fixture(forbidden, '#!/bin/bash\nexit 99\n');
  }
  fixture(`gnome-extension/${uuid}/metadata.json`, JSON.stringify({uuid}));
  for (const file of ['extension.js', 'quickSettings.js', 'shared.js', 'stylesheet.css']) {
    fixture(`gnome-extension/${uuid}/${file}`);
  }
  for (const model of ['buds', 'pro', 'max']) {
    fixture(`icons/pods-${model}-symbolic.svg`);
    fixture(`gnome-extension/${uuid}/pods-${model}-symbolic.svg`);
  }
  fixture('licenses/LICENSE');
  fixture('licenses/third-party-licenses.txt');
  execFileSync('tar', ['-cf', archive, '-C', work, release]);

  put(join(work, 'bin/curl'), `#!/bin/bash
set -eu
while (($# > 1)); do
  if [[ $1 == --output ]]; then out=$2; shift; fi
  shift
done
case "$1" in
  "$URL") cp "$FIXTURE" "$out" ;;
  "$URL.minisig") printf 'test signature' > "$out" ;;
  *) exit 1 ;;
esac
`, 0o755);
  put(join(work, 'bin/minisign'), `#!/bin/bash
set -eu
[[ $1 == -Vqm && $3 == -x && $5 == -p && $6 == "$SRCDIR/mkosi.images/pods/pods-release.pub" ]]
cmp "$2" "$FIXTURE"
[[ -s $4 ]]
exit "$SIGNATURE_RESULT"
`, 0o755);
  // Copy the script's inputs to a scratch source tree. No network and no
  // execution of the payload are involved.
  for (const file of ['shared/download/verified-download.sh', 'mkosi.images/pods/pods-release.pub',
                      'mkosi.images/pods/pods-session.conf', 'mkosi.images/pods/pods-session.sh']) {
    put(join(work, file), read(join(root, file)));
  }
  const env = {...process.env, SRCDIR: work, ARTIFACTDIR: join(work, 'out'),
    PATH: `${join(work, 'bin')}:${process.env.PATH}`, FIXTURE: archive, URL: url};
  delete env.CHECKSUMS_FILE;
  const writePin = sha256 => put(join(work, 'shared/download/sysext-checksums.json'),
    JSON.stringify({pods: {url, sha256, version}}));
  const run = signature => spawnSync(join(image, 'mkosi.build.chroot'), {env: {...env, SIGNATURE_RESULT: signature}, encoding: 'utf8'});
  writePin('0'.repeat(64));
  const wrongHash = run('0');
  assert.notEqual(wrongHash.status, 0);
  assert.match(wrongHash.stderr, /Checksum mismatch for pods/);
  assert.equal(existsSync(deb), false);

  writePin(createHash('sha256').update(readFileSync(archive)).digest('hex'));
  assert.equal(run('9').status, 9);
  assert.equal(existsSync(deb), false);
  const built = run('0');
  assert.equal(built.status, 0, built.stderr);
  const dest = join(work, 'unpacked');
  execFileSync('dpkg-deb', ['-x', deb, dest]);
  const files = readdirSync(dest, {recursive: true, withFileTypes: true})
    .filter(entry => !entry.isDirectory()).map(entry => join(entry.parentPath, entry.name).slice(dest.length));
  assert.deepEqual(files.sort(), read(join(image, 'required-paths.txt')).trim().split('\n').sort());
  assert.equal(read(join(dest, 'usr/lib/systemd/user/podsd.service')), unit);
  assert.equal(readlinkSync(join(dest, 'usr/lib/systemd/user/graphical-session.target.wants/podsd.service')), '../podsd.service');
  assert.equal(readlinkSync(join(dest, 'usr/bin/pods-ctl')), 'pods');
  assert.equal(execFileSync('dpkg-deb', ['-f', deb, 'Version'], {encoding: 'utf8'}).trim(), version);
});
