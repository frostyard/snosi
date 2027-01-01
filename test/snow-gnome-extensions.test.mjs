// SPDX-License-Identifier: GPL-2.0-or-later
import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import test from 'node:test';

const snow = new URL('../shared/snow/', import.meta.url);
const guard = fileURLToPath(new URL('finalize/gnome-extensions.chroot', snow));
const gsconnect = 'gsconnect@andyholmes.github.io';
const welcome = 'snow-welcome@frostyard.org';
const appindicator = 'ubuntu-appindicators@ubuntu.com';
const hotedge = 'hotedge@jonathan.jdoda.ca';
const logomenu = 'logomenu@aryan_k';
const bazaar = 'bazaar-integration@kolunmi.github.io';
const suites = {
    trixie: {version: '48.7-0+deb13u2', major: '48', indicator: ['45', '46', '47', '48']},
    forky: {version: '51.0-4+b1', major: '51', indicator: ['45', '46', '47', '48', '49', '50', '51']},
};

function writeExtension(root, uuid, versions) {
    const dir = join(root, 'usr/share/gnome-shell/extensions', uuid);
    mkdirSync(dir, {recursive: true});
    writeFileSync(join(dir, 'extension.js'), '');
    writeFileSync(join(dir, 'metadata.json'), JSON.stringify({uuid, 'shell-version': versions}));
    return dir;
}

function fixture(t, suite) {
    const root = mkdtempSync(join(tmpdir(), 'snow-gnome-extensions-'));
    t.after(() => rmSync(root, {recursive: true, force: true}));
    const db = join(root, 'var/lib/dpkg');
    mkdirSync(db, {recursive: true});
    writeFileSync(join(db, 'status'), [
        'Package: gnome-shell', 'Status: install ok installed', 'Architecture: amd64',
        'Maintainer: fixture', 'Description: fixture', `Version: ${suite.version}`, '',
    ].join('\n'));

    const schemas = join(root, 'usr/share/glib-2.0/schemas');
    mkdirSync(schemas, {recursive: true});
    writeFileSync(join(schemas, 'org.gnome.shell.gschema.xml'), `<schemalist>
        <schema id="org.gnome.shell" path="/org/gnome/shell/">
            <key name="enabled-extensions" type="as"><default>[]</default></key>
        </schema>
    </schemalist>`);
    const override = readFileSync(new URL(
        'tree/usr/share/glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override', snow), 'utf8');
    const enabled = override.match(/^enabled-extensions=(\[.*\])$/m)?.[1];
    assert.ok(enabled, 'Snow factory extension list');
    // Model the staged value after snow.postinst.chroot appends Welcome.
    writeFileSync(join(schemas, 'zz0-01-snowlinux-desktop.gschema.override'),
        `[org.gnome.shell]\nenabled-extensions=${enabled.slice(0, -1)}, '${welcome}']\n`);
    execFileSync('glib-compile-schemas', ['--strict', schemas]);

    // Snapshot shell-version arrays from Debian AppIndicator 59-4 / 66-1
    // and the verified Hotedge, Logomenu and Bazaar build recipes (2026-12-31).
    writeExtension(root, appindicator, suite.indicator);
    writeExtension(root, gsconnect, ['46', '47', '48', ...(suite.major === '51' ? ['49', '50', '51'] : [])]);
    writeExtension(root, hotedge, ['45', '46', '47', '48', '49', '51']);
    writeExtension(root, logomenu, ['46', '47', '48', '49', '51']);
    writeExtension(root, bazaar, ['48', '49', '50', '51']);
    cpSync(fileURLToPath(new URL(`tree/usr/share/gnome-shell/extensions/${welcome}/`, snow)),
        join(root, 'usr/share/gnome-shell/extensions', welcome), {recursive: true});
    return root;
}

function run(root) {
    const result = spawnSync(guard, [root], {
        encoding: 'utf8', env: {...process.env, SRCDIR: fileURLToPath(new URL('../', import.meta.url))},
    });
    assert.ifError(result.error);
    return result;
}

for (const [name, suite] of Object.entries(suites)) {
    test(`Snow extension guard accepts the ${name} fixture`, t => {
        const {status, stdout, stderr} = run(fixture(t, suite));
        assert.equal(status, 0, stdout + stderr);
        for (const uuid of [logomenu, appindicator, hotedge, bazaar, welcome, gsconnect])
            assert.ok(stdout.includes(`${uuid} supports GNOME Shell ${suite.major}`), stdout);
        assert.match(stdout, /intuneme@frostyard\.org is installed per user by the intuneme CLI/);
    });
}

test('Snow extension guard accepts a Debian GNOME Shell prerelease without a minor', t => {
    const {status, stdout, stderr} = run(fixture(t, {...suites.trixie, version: '48~rc-2'}));
    assert.equal(status, 0, stdout + stderr);
    assert.ok(stdout.includes('installed gnome-shell 48~rc-2 (major 48)'), stdout);
});

test('Snow extension guard names an extension missing the Shell major', t => {
    const root = fixture(t, suites.forky);
    writeExtension(root, hotedge, ['48', '51.0']);
    const {status, stderr} = run(root);
    assert.equal(status, 1, stderr);
    assert.ok(stderr.includes(`${hotedge}: metadata.json does not list GNOME Shell 51`), stderr);
});

test('Snow extension guard names a missing factory-enabled extension', t => {
    const root = fixture(t, suites.trixie);
    rmSync(join(root, 'usr/share/gnome-shell/extensions', welcome), {recursive: true});
    const {status, stderr} = run(root);
    assert.equal(status, 1, stderr);
    assert.ok(stderr.includes(`${welcome}: missing extension.js`), stderr);
});

test('Snow rejects an unsupported GSConnect even though it is opt-in', t => {
    const root = fixture(t, suites.forky);
    writeExtension(root, gsconnect, ['48']);
    const {status, stderr} = run(root);
    assert.equal(status, 1, stderr);
    assert.ok(stderr.includes(`${gsconnect}: metadata.json does not list GNOME Shell 51`), stderr);
});

test('Snow rejects factory-enabled GSConnect', t => {
    const root = fixture(t, suites.forky);
    const schemas = join(root, 'usr/share/glib-2.0/schemas');
    writeFileSync(join(schemas, 'zzzz-test.gschema.override'),
        `[org.gnome.shell]\nenabled-extensions=['${gsconnect}']\n`);
    execFileSync('glib-compile-schemas', ['--strict', schemas]);
    const {status, stderr} = run(root);
    assert.equal(status, 1, stderr);
    assert.ok(stderr.includes(`${gsconnect} must not be factory-enabled`), stderr);
});
