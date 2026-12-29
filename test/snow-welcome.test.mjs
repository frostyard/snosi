// SPDX-License-Identifier: GPL-2.0-or-later
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {runInNewContext} from 'node:vm';

const dir = new URL('../shared/snow/tree/usr/share/', import.meta.url);
const uuid = 'snow-welcome@frostyard.org';
const appID = 'org.frostyard.ChairLift.FirstRun';
const extension = new URL(`gnome-shell/extensions/${uuid}/`, dir);

function emitter() {
    const handlers = new Map();
    return {
        connect(name, fn) {
            assert.ok(!handlers.has(name));
            handlers.set(name, fn);
            return name;
        },
        disconnect(id) {
            assert.ok(handlers.delete(id));
        },
        emit(name, ...args) {
            handlers.get(name)?.(this, ...args);
        },
        handlers,
    };
}

function shell(startingUp) {
    const actors = [];
    const activated = [];
    const layoutManager = {...emitter(), _startingUp: startingUp};
    const windowManager = emitter();
    const main = {layoutManager, overview: {visible: true}, activateWindow: win => activated.push(win)};
    const code = readFileSync(new URL('extension.js', extension), 'utf8')
        .replace(/^import .*$/gm, '')
        .replace('export default class', '(class') + ')';
    const Welcome = runInNewContext(code, {
        Extension: class {},
        Main: main,
        global: {window_manager: windowManager, get_window_actors: () => actors},
    });
    const instance = new Welcome();
    instance.enable();
    return {actors, activated, main, layoutManager, windowManager, instance};
}

function actor(id, gtk = true) {
    return {mapped: true, meta_window: {
        get_gtk_application_id: () => gtk ? id : null,
        get_wm_class: () => gtk ? null : id,
    }};
}

test('Snow enables Welcome integration for the two GNOME Shell majors', () => {
    const metadata = JSON.parse(readFileSync(new URL('metadata.json', extension), 'utf8'));
    const settings = readFileSync(new URL('glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override', dir), 'utf8');
    assert.equal(metadata.uuid, uuid);
    assert.deepEqual(metadata['shell-version'], ['48', '51']);
    const postinst = readFileSync(new URL('../shared/snow/scripts/postinstall/snow.postinst.chroot', import.meta.url), 'utf8');
    assert.match(settings, /^enabled-extensions=\[.+\]$/m);
    assert.ok(postinst.includes(`'${uuid}']`));
    assert.match(postinst, /desktop_defaults=\/usr\/share\/glib-2\.0\/schemas\/zz0-01-snowlinux-desktop\.gschema\.override/);
});

test('first-login surfaces say Snow Manager without changing the launcher identity', () => {
    const metadata = JSON.parse(readFileSync(new URL('metadata.json', extension), 'utf8'));
    assert.match(metadata.description, /\bSnow Manager\b/);
    assert.doesNotMatch(metadata.description, /\bChairLift\b/i);
    const entry = readFileSync(new URL(`../../etc/xdg/autostart/${appID}.desktop`, dir), 'utf8');
    assert.match(entry, /^Name=Snow Manager First Run$/m);
    assert.match(entry, /^Exec=\/usr\/bin\/chairlift-first-run$/m);
    assert.match(entry, /^Icon=org\.frostyard\.ChairLift$/m);
});

test('an early Welcome with an unmapped actor is presented after startup', () => {
    const s = shell(true);
    const welcome = {...actor(appID), mapped: false};
    s.actors.push(welcome);
    s.windowManager.emit('map', welcome);
    assert.deepEqual(s.activated, []);
    s.layoutManager._startingUp = false;
    s.layoutManager.emit('startup-complete');
    assert.deepEqual(s.activated, [welcome.meta_window]);
    assert.equal(s.windowManager.handlers.size, 0);
    assert.equal(s.layoutManager.handlers.size, 0);
});

test('a Welcome mapped late is handled once; regular windows leave the overview alone', () => {
    const s = shell(false);
    const welcome = actor(appID, false);
    s.windowManager.emit('map', actor('org.frostyard.ChairLift'));
    assert.deepEqual(s.activated, []);
    s.windowManager.emit('map', welcome);
    s.windowManager.emit('map', welcome);
    assert.deepEqual(s.activated, [welcome.meta_window]);
});

test('no focus grab outside the overview or after the extension is disabled', () => {
    const s = shell(false);
    s.main.overview.visible = false;
    s.windowManager.emit('map', actor(appID));
    assert.deepEqual(s.activated, []);
    const t = shell(true);
    t.instance.disable();
    t.actors.push(actor(appID));
    t.layoutManager.emit('startup-complete');
    t.windowManager.emit('map', actor(appID));
    assert.deepEqual(t.activated, []);
});
