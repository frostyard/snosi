// SPDX-License-Identifier: GPL-2.0-or-later
// Imported before either Debian entry point evaluates any GSConnect code.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import System from 'system';

const uuid = 'gsconnect@andyholmes.github.io';
const shellName = 'org.gnome.Shell';
const shellPath = '/org/gnome/Shell';
const shellInterface = 'org.gnome.Shell.Extensions';
const extensionPath = `/usr/share/gnome-shell/extensions/${uuid}`;
const active = 1; // GNOME Shell ExtensionState.ACTIVE on both suites.

function stop(reason) {
    printerr(`Snow GSConnect: ${reason}`);
    // Do not wait for upstream's keep-alive or for a session logout. The
    // kernel closes the sockets even if the GNOME UI is no longer reachable.
    System.exit(1);
}

// Keep both GSettings instances alive for the life of the importing process.
let shell, gsconnect;
try {
    shell = new Gio.Settings({schema_id: 'org.gnome.shell'});
    gsconnect = new Gio.Settings({schema_id: 'org.gnome.Shell.Extensions.GSConnect'});
    const bus = Gio.DBus.session;
    function checkSettings() {
        if (shell.get_boolean('disable-user-extensions') ||
            !shell.get_strv('enabled-extensions').includes(uuid) ||
            shell.get_strv('disabled-extensions').includes(uuid) ||
            !gsconnect.get_boolean('enabled'))
            stop('disabled in this session');
    }

    // Subscribe before reading the initial state, so a change during startup
    // cannot leave an already-running process unmonitored.
    shell.connect('changed::enabled-extensions', checkSettings);
    shell.connect('changed::disabled-extensions', checkSettings);
    shell.connect('changed::disable-user-extensions', checkSettings);
    gsconnect.connect('changed::enabled', checkSettings);
    bus.signal_subscribe(shellName, shellInterface, 'ExtensionStateChanged',
        shellPath, uuid, Gio.DBusSignalFlags.NONE,
        (_bus, _sender, _path, _interface, _signal, parameters) => {
            const [, info] = parameters.recursiveUnpack();
            if (info.state !== active || info.path !== extensionPath)
                stop('the image extension is no longer active');
        });
    bus.signal_subscribe('org.freedesktop.DBus', 'org.freedesktop.DBus',
        'NameOwnerChanged', '/org/freedesktop/DBus', shellName, Gio.DBusSignalFlags.NONE,
        (_bus, _sender, _path, _interface, _signal, parameters) => {
            const [, oldOwner] = parameters.deepUnpack();
            if (oldOwner)
                stop('GNOME Shell left the session');
        });
    bus.connect('closed', () => stop('session bus closed'));

    checkSettings();
    const [info] = bus.call_sync(shellName, shellPath, shellInterface, 'GetExtensionInfo',
        new GLib.Variant('(s)', [uuid]), new GLib.VariantType('(a{sv})'),
        Gio.DBusCallFlags.NO_AUTO_START, 2000, null).recursiveUnpack();
    if (info.state !== active || info.path !== extensionPath)
        stop('the image extension is not active');
} catch (error) {
    stop(`cannot verify opt-in: ${error.message}`);
}
