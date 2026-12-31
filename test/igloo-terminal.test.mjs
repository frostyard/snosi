// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, readlinkSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';

const hook = 'shared/suite/forky/igloo-terminal.postinst.chroot';
const script = 'shared/suite/forky/igloo-terminal.py';
const schema = 'org.gnome.shell.extensions.logo-menu.gschema.xml';
const nativeDesktop = '[Desktop Entry]\nName=Terminal\nExec=igloo-terminal\n' +
    'DBusActivatable=true\nIcon=org.frostyard.Igloo\nType=Application\n';
const terminalCode = "this._addCommandItem(_('Terminal'), this._settings.get_string('menu-button-terminal'));\n";
const oldTerminal = 'ptyxis --new-window';
const oldBrew = "/usr/bin/ptyxis -s -T 'Bold Brew' -- /usr/bin/bbrew-helper";
const newBrew = oldBrew.replace('/usr/bin/ptyxis', '/usr/bin/igloo-terminal');
const shortcut = 'shared/suite/forky/snow-tree/etc/dconf/db/distro.d/02-snow-terminal';
const read = path => readFileSync(path, 'utf8');

function image(t) {
    const root = mkdtempSync(join(tmpdir(), 'snow-terminal-'));
    t.after(() => rmSync(root, {recursive: true, force: true}));
    const menu = join(root, 'usr/share/gnome-shell/extensions/logomenu@aryan_k');
    const apps = join(root, 'usr/share/applications');
    const schemas = join(root, 'usr/share/glib-2.0/schemas');
    const providers = join(root, 'usr/share/nautilus-python/extensions');
    const bin = join(root, 'usr/bin');
    for (const dir of [join(menu, 'schemas'), apps, schemas, providers, bin])
        mkdirSync(dir, {recursive: true});
    const f = {
        root,
        native: join(apps, 'org.frostyard.Igloo.desktop'),
        legacy: join(apps, 'org.gnome.Ptyxis.desktop'),
        brew: join(apps, 'bbrew.desktop'),
        stockCommand: join(bin, 'ptyxis'),
        provider: join(providers, 'igloo-nautilus.py'),
        extension: join(menu, 'extension.js'),
        extensionSchema: join(menu, 'schemas', schema),
        compiled: join(menu, 'schemas/gschemas.compiled'),
        globalSchema: join(schemas, schema),
    };
    writeFileSync(join(bin, 'igloo-terminal'), '#!/bin/sh\nprintf "<%s>\\n" "$@"\n', {mode: 0o755});
    writeFileSync(f.native, nativeDesktop);
    writeFileSync(f.provider, '# Igloo Files provider from the package\n');
    writeFileSync(f.extension, terminalCode);
    writeFileSync(f.brew, `[Desktop Entry]\nExec=${oldBrew.replaceAll("'", '"')}\n`);
    const xml = `<schemalist><schema id="org.gnome.shell.extensions.logo-menu" path="/org/gnome/shell/extensions/Logo-menu/">
      <key type="s" name="menu-button-terminal"><default>"${oldTerminal}"</default></key>
      <key type="s" name="menu-button-bold-brew"><default>"${oldBrew}"</default></key>
    </schema></schemalist>`;
    writeFileSync(f.extensionSchema, xml);
    writeFileSync(f.globalSchema, xml);
    return f;
}

function stage(f) {
    return spawnSync('python3', ['-c', 'from pathlib import Path; import runpy, sys; ' +
        'runpy.run_path(sys.argv[1])["stage"](Path(sys.argv[2]))', script, f.root],
    {encoding: 'utf8'});
}

test('Forky reuses the Ptyxis launcher and command without rewriting favorites or shortcuts', t => {
    const f = image(t);
    const provider = read(f.provider);
    const result = stage(f);
    assert.equal(result.status, 0, result.stderr);
    assert.match(read(f.legacy), /\nExec=\/usr\/bin\/igloo-terminal\n/);
    assert.match(read(f.legacy), /\nDBusActivatable=false\nStartupWMClass=org.frostyard.Igloo\n/);
    assert.doesNotMatch(read(f.legacy), /NoDisplay=true/);
    assert.equal(read(f.native), nativeDesktop.replace('[Desktop Entry]\n', '[Desktop Entry]\nNoDisplay=true\n'));
    assert.match(read('shared/snow/tree/usr/share/glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override'),
        /^favorite-apps=.*'org\.gnome\.Ptyxis\.desktop'/m);
    assert.equal(readlinkSync(f.stockCommand), 'igloo-terminal');
    assert.equal(execFileSync(f.stockCommand, ['--new-window', 'a b'], {encoding: 'utf8'}), '<--new-window>\n<a b>\n');
    assert.equal(read(f.provider), provider);
});

test('Forky updates the compiled Terminal default and the Bold Brew desktop launcher without patching menu code', t => {
    const f = image(t);
    const result = stage(f);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(read(f.extension), terminalCode);
    assert.match(read(f.globalSchema), /<default>"\/usr\/bin\/igloo-terminal --new-window"<\/default>/);
    assert.ok(read(f.globalSchema).includes(`<default>"${newBrew}"</default>`));
    assert.equal(read(f.extensionSchema), read(f.globalSchema));
    assert.ok(existsSync(f.compiled));
    const terminal = execFileSync('gsettings', ['--schemadir', join(f.compiled, '..'), 'get',
        'org.gnome.shell.extensions.logo-menu', 'menu-button-terminal'], {
        env: {...process.env, GSETTINGS_BACKEND: 'memory'}, encoding: 'utf8',
    });
    assert.equal(terminal.trim(), "'/usr/bin/igloo-terminal --new-window'");
    assert.ok(read(f.brew).includes(`Exec=${newBrew.replaceAll("'", '"')}`));
});

test('fails closed if Ptyxis was pulled in, Igloo is incomplete or the pinned terminal default drifted', t => {
    for (const [mutate, error] of [
        [f => writeFileSync(f.legacy, 'stock'), /refusing to replace/],
        [f => writeFileSync(f.stockCommand, 'stock'), /refusing to replace/],
        [f => rmSync(f.provider), /missing Igloo executable or its packaged Files menu provider/],
        [f => {
            for (const path of [f.extensionSchema, f.globalSchema])
                writeFileSync(path, read(path).replace(oldTerminal, 'changed upstream'));
        }, /expected one occurrence/],
    ]) {
        const f = image(t);
        mutate(f);
        const result = stage(f);
        assert.notEqual(result.status, 0);
        assert.match(result.stderr, error);
        assert.equal(read(f.native), nativeDesktop);
        assert.ok(!existsSync(f.compiled));
    }
});

test('only the Forky Snow composition gets the new terminal, Files loader and shortcut', () => {
    const neutral = read('shared/packages/snow/mkosi.conf');
    const trixie = read('shared/packages/snow/trixie.conf');
    const forky = read('shared/packages/snow/forky.conf');
    assert.doesNotMatch(neutral, /\b(?:ptyxis|frostyard-igloo-terminal|python3-nautilus)\b/);
    assert.match(trixie, /^\[Match\]\nRelease=trixie\n[\s\S]*^Packages=ptyxis$/m);
    assert.doesNotMatch(trixie, /^Packages=frostyard-igloo-terminal$/m);
    assert.match(forky, /^\[Match\]\nRelease=forky\n[\s\S]*^Packages=frostyard-igloo-terminal\n\s+python3-nautilus$/m);
    const fragment = read('shared/suite/forky/snow.conf');
    assert.match(fragment, /^\[Match\]\nRelease=forky\n/);
    assert.ok(fragment.includes(`PostInstallationScripts=%D/${hook}`));
    assert.match(read(shortcut), /^command='\/usr\/bin\/igloo-terminal --new-window'$/m);
    assert.match(read(shortcut), /^binding='<Control><Alt>t'$/m);
    assert.doesNotMatch(read(shortcut), /\[.*lock/);
});
