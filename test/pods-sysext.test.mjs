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
const put = (file, text, mode) => {
  mkdirSync(dirname(file), {recursive: true});
  writeFileSync(file, text, {mode});
};

function verifySessionUnit(work, dest) {
  const units = join(dest, 'usr/lib/systemd/user');
  const dropin = 'podsd.service.d/10-pods-session.conf';
  const runtime = join(work, 'runtime');
  mkdirSync(runtime, {mode: 0o700});

  // verify --root= does not support --user. Copy the actual combined unit
  // into the scratch root's system search path to exercise ExecStart parsing
  // and check the wrapper exists and is executable without ever running it.
  const verifyUnits = join(dest, 'usr/lib/systemd/system');
  for (const file of ['podsd.service', dropin]) {
    put(join(verifyUnits, file), read(join(units, file)));
  }
  for (const target of ['sysinit', 'basic', 'shutdown', 'graphical-session', 'gnome-session@gnome']) {
    put(join(verifyUnits, `${target}.target`), '[Unit]\nDescription=Fixture target\n');
  }
  const verified = spawnSync('systemd-analyze', [`--root=${dest}`, '--man=no', 'verify', 'podsd.service'], {encoding: 'utf8'});
  assert.equal(verified.status, 0, verified.error?.message ?? verified.stderr);
  assert.match(read(join(units, dropin)), /^ExecStart=\/usr\/libexec\/pods-session$/m);

  // Minimal Forky session graph: all three GNOME session instances reach the
  // graphical target, but only the normal desktop should pull in Pods.
  put(join(units, 'gnome-session@.target'),
    '[Unit]\nDefaultDependencies=no\nRequires=gnome-session.target\n');
  put(join(units, 'gnome-session.target'),
    '[Unit]\nDefaultDependencies=no\nBindsTo=graphical-session.target\nBefore=graphical-session.target\n');
  for (const target of ['basic', 'shutdown', 'graphical-session']) {
    put(join(units, `${target}.target`), '[Unit]\nDescription=Fixture target\n');
  }
  if (process.getuid() !== 0) {
    for (const session of ['gnome', 'gnome-login', 'gnome-initial-setup']) {
      const result = spawnSync('/usr/lib/systemd/systemd', ['--user', '--test', `--unit=gnome-session@${session}.target`],
        {env: {...process.env, XDG_RUNTIME_DIR: runtime, SYSTEMD_UNIT_PATH: units}, encoding: 'utf8'});
      assert.equal(result.status, 0, result.error?.message ?? result.stderr);
      assert.match(result.stdout, /Action: graphical-session[.]target -> start/);
      assert.equal(/Action: podsd[.]service -> start/.test(result.stdout), session === 'gnome', session);
    }
  }
  // The upstream [Install] directive must not recreate the broad wants link
  // if someone uses systemctl enable instead of the packaged vendor link.
  execFileSync('systemctl', ['--global', `--root=${dest}`, 'enable', 'podsd.service']);
  assert.deepEqual(readdirSync(join(dest, 'etc/systemd/user')), ['gnome-session@gnome.target.wants']);
}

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
  const fixture = (file, text = 'fixture\n') => put(join(work, release, file), text);
  const unit = '[Unit]\nAfter=graphical-session.target\nPartOf=graphical-session.target\n[Service]\nType=simple\nExecStart=/usr/bin/pods daemon\n[Install]\nWantedBy=graphical-session.target\n';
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
  assert.equal(readlinkSync(join(dest, 'usr/lib/systemd/user/gnome-session@gnome.target.wants/podsd.service')), '../podsd.service');
  assert.equal(readlinkSync(join(dest, 'usr/bin/pods-ctl')), 'pods');
  assert.equal(execFileSync('dpkg-deb', ['-f', deb, 'Version'], {encoding: 'utf8'}).trim(), version);
  verifySessionUnit(work, dest);
});

test('Pods session wrapper runs the daemon and suppresses only missing BlueZ bus names', t => {
  const work = mkdtempSync(join(tmpdir(), 'snosi-pods-session-'));
  t.after(() => rmSync(work, {recursive: true, force: true}));
  const daemon = join(work, 'pods');
  const sweep = "bluez: cannot read BlueZ's devices:";
  const dbus = 'org.freedesktop.DBus.Error.';
  const keep = [`${sweep} ${dbus}AccessDenied`, `${sweep} no answer within 2000 ms`,
    `another operation: ${dbus}ServiceUnknown`, 'state: permission denied'];
  put(daemon, `#!/bin/bash
printf '%s\\n' "$#:$*"
cat >&2 <<'MESSAGES'
${sweep} ${dbus}ServiceUnknown
${keep[0]}
${sweep} ${dbus}NameHasNoOwner
${keep.slice(1).join('\n')}
MESSAGES
exit 23
`, 0o755);
  // Redirect only the fixed daemon path into scratch; test the shipped
  // arguments, stderr pipeline, and exec/exit behavior without running Pods.
  const wrapper = read(join(image, 'pods-session.sh')).replace('/usr/bin/pods', '"$PODS_TEST_DAEMON"');
  const result = spawnSync('bash', ['-c', wrapper],
    {env: {...process.env, PODS_TEST_DAEMON: daemon}, encoding: 'utf8'});
  assert.equal(result.status, 23, result.error?.message ?? result.stderr);
  assert.equal(result.stdout, '1:daemon\n');
  assert.equal(result.stderr, `${keep.join('\n')}\n`);
});
