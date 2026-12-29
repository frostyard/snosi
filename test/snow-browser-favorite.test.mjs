// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';

const share = new URL('../shared/snow/tree/usr/share/', import.meta.url);

test('Snow suggests the ChairLift default browser in the dash, not optional Edge', () => {
    const apps = JSON.parse(readFileSync(new URL('snow/first-run/apps.json', share), 'utf8'));
    const defaults = apps.browsers.filter(browser => browser.active !== false);
    assert.deepEqual(defaults.map(browser => browser.id), ['org.mozilla.firefox']);

    const schema = readFileSync(new URL('glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override', share), 'utf8');
    const favorites = schema.match(/^favorite-apps=\[(.*)\]$/m)[1];
    const ids = [...favorites.matchAll(/'([^']+)'/g)].map(match => match[1]);
    assert.equal(ids[0], `${defaults[0].id}.desktop`);
    assert.ok(!ids.includes('microsoft-edge.desktop'));
});
