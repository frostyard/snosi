// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';

const share = new URL('../shared/snow/tree/usr/share/', import.meta.url);

function favoriteIds() {
    const schema = readFileSync(new URL('glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override', share), 'utf8');
    const favorites = schema.match(/^favorite-apps=\[(.*)\]$/m)[1];
    return [...favorites.matchAll(/'([^']+)'/g)].map(match => match[1]);
}

test('Snow lists Firefox in the core set and offers it as a first-run fallback', () => {
    const firefox = 'org.mozilla.firefox';
    const core = JSON.parse(readFileSync(new URL('../flatpaks/snow.json', import.meta.url), 'utf8'));
    assert.deepEqual(core.flatpaks.filter(app => app.id === firefox), [{id: firefox, name: 'Firefox'}]);

    const apps = JSON.parse(readFileSync(new URL('snow/first-run/apps.json', share), 'utf8'));
    const defaults = apps.browsers.filter(browser => browser.active !== false);
    assert.deepEqual(defaults.map(browser => browser.id), [firefox]);

    assert.deepEqual(favoriteIds().slice(0, 2), [`${firefox}.desktop`, 'microsoft-edge.desktop']);
});

test('Snow pins the main ChairLift launcher directly after Bazaar', () => {
    const ids = favoriteIds();
    const chairLift = 'org.frostyard.ChairLift.desktop';
    const index = ids.indexOf(chairLift);
    assert.ok(index > 0);
    assert.equal(ids[index - 1], 'io.github.kolunmi.Bazaar.desktop');
    assert.equal(ids.lastIndexOf(chairLift), index);
    assert.ok(!ids.includes('org.frostyard.ChairLift.FirstRun.desktop'));
});
