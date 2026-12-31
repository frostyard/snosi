// SPDX-License-Identifier: GPL-2.0-or-later
// Imported before either Debian entry point evaluates any GSConnect code.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import System from 'system';

const uuid = 'gsconnect@andyholmes.github.io';
const shellName = 'org.gnome.Shell';
const shellPath = '/org/gnome/Shell';
const shellInterface = 'org.gnome.Shell.Extensions';
const lockInterface = 'org.frostyard.Snow.GSConnect';
const lockPath = '/org/frostyard/Snow/GSConnect';
const extensionPath = `/usr/share/gnome-shell/extensions/${uuid}`;
// GNOME Shell ExtensionState values on both suites.
const active = 1;
const settingsWaitMs = 10000;
const transitional = [2, 7, 8]; // INACTIVE, DEACTIVATING, ACTIVATING

function stop(reason) {
    printerr(`Snow GSConnect: ${reason}`);
    // The kernel closes the sockets even if the GNOME UI is unreachable.
    System.exit(1);
}

// Keep both GSettings instances alive for the life of the importing process.
let shell, gsconnect;
try {
    shell = new Gio.Settings({schema_id: 'org.gnome.shell'});
    gsconnect = new Gio.Settings({schema_id: 'org.gnome.Shell.Extensions.GSConnect'});
    // Gio's shared session connection already exits on bus closure.
    const bus = Gio.DBus.session;
    let admitted = false;
    let keptWhileLocked = false;
    let unlockCheck = 0;

    function settingsAllowStart() {
        return !shell.get_boolean('disable-user-extensions') &&
            shell.get_strv('enabled-extensions').includes(uuid) &&
            !shell.get_strv('disabled-extensions').includes(uuid) &&
            gsconnect.get_boolean('enabled');
    }

    function checkSettings() {
        if (!admitted)
            return;
        if (!settingsAllowStart())
            stop('disabled in this session');
        if (keptWhileLocked && !gsconnect.get_boolean('keep-alive-when-locked'))
            stop('keep-alive while locked is disabled');
    }

    function query(path, iface, method, args, replyType) {
        return bus.call_sync(shellName, path, iface, method, args,
            new GLib.VariantType(replyType), Gio.DBusCallFlags.NO_AUTO_START, 2000, null)
            .recursiveUnpack()[0];
    }

    function extensionInfo() {
        return query(shellPath, shellInterface, 'GetExtensionInfo', new GLib.Variant('(s)', [uuid]), '(a{sv})');
    }

    function requireActive() {
        const info = extensionInfo();
        if (info.state !== active || info.path !== extensionPath)
            stop('the image extension is not active');
    }

    function guarded(callback) {
        return (...args) => {
            try {
                return callback(...args);
            } catch (error) {
                stop(`cannot verify opt-in: ${error.message}`);
            }
        };
    }

    function waitForSettings() {
        if (settingsAllowStart())
            return;

        // Shell and the tile see their writes before the service's dconf
        // client does. Let that client catch up, without entering GSConnect's
        // code or opening a socket. Never grant permission on Shell alone.
        const deadline = GLib.get_monotonic_time() + settingsWaitMs * 1000;
        const wait = GLib.MainLoop.new(null, false);
        GLib.timeout_add(GLib.PRIORITY_DEFAULT, 50, guarded(() => {
            if (GLib.get_monotonic_time() < deadline && !settingsAllowStart())
                return GLib.SOURCE_CONTINUE;
            wait.quit();
            return GLib.SOURCE_REMOVE;
        }));
        wait.run();

        if (GLib.get_monotonic_time() >= deadline || !settingsAllowStart())
            stop('disabled in this session');
        requireActive();
        if (!settingsAllowStart())
            stop('disabled in this session');
    }

    function cancelUnlockCheck() {
        if (unlockCheck) {
            GLib.Source.remove(unlockCheck);
            unlockCheck = 0;
        }
    }

    function recheckAfterUnlock() {
        if (!unlockCheck) {
            // Shell changes mode before the extension finishes re-enabling.
            // Only a process already admitted through the lock gets this grace.
            unlockCheck = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 2000, guarded(() => {
                checkSettings();
                const info = extensionInfo();
                if (info.state !== active || info.path !== extensionPath)
                    stop('the image extension did not reactivate after unlock');
                keptWhileLocked = false;
                unlockCheck = 0;
                return GLib.SOURCE_REMOVE;
            }));
        }
    }

    function checkRunningState(info) {
        checkSettings();
        if (info.path !== extensionPath)
            stop('the image extension is no longer active');
        if (info.state === active) {
            keptWhileLocked = false;
            cancelUnlockCheck();
            return;
        }
        if (!transitional.includes(info.state) || !gsconnect.get_boolean('keep-alive-when-locked'))
            stop('the image extension is no longer active');
        // ScreenSaver.GetActive lags the mode switch (it waits for the fade).
        // Read the Shell mode directly from the reviewed system extension.
        if (query(lockPath, lockInterface, 'GetLocked', null, '(b)')) {
            keptWhileLocked = true;
            cancelUnlockCheck();
        } else if (keptWhileLocked) {
            recheckAfterUnlock();
        } else {
            stop('the image extension is no longer active');
        }
    }

    // Subscribe before reading the initial state, so a change during startup
    // cannot leave an already-running process unmonitored.
    shell.connect('changed::enabled-extensions', guarded(checkSettings));
    shell.connect('changed::disabled-extensions', guarded(checkSettings));
    shell.connect('changed::disable-user-extensions', guarded(checkSettings));
    gsconnect.connect('changed::enabled', guarded(checkSettings));
    gsconnect.connect('changed::keep-alive-when-locked', guarded(checkSettings));
    bus.signal_subscribe(shellName, shellInterface, 'ExtensionStateChanged',
        shellPath, uuid, Gio.DBusSignalFlags.NONE,
        guarded((_bus, _sender, _path, _interface, _signal, parameters) => {
            if (!admitted) {
                // A queued transition can predate our startup query.
                requireActive();
                return;
            }
            const [, info] = parameters.recursiveUnpack();
            checkRunningState(info);
        }));
    bus.signal_subscribe(shellName, lockInterface, 'LockChanged', lockPath,
        null, Gio.DBusSignalFlags.NONE,
        guarded((_bus, _sender, _path, _interface, _signal, parameters) => {
            if (keptWhileLocked) {
                if (parameters.deepUnpack()[0])
                    cancelUnlockCheck();
                else
                    recheckAfterUnlock();
            }
        }));
    bus.signal_subscribe('org.freedesktop.DBus', 'org.freedesktop.DBus',
        'NameOwnerChanged', '/org/freedesktop/DBus', shellName, Gio.DBusSignalFlags.NONE,
        (_bus, _sender, _path, _interface, _signal, parameters) => {
            const [, oldOwner] = parameters.deepUnpack();
            if (oldOwner)
                stop('GNOME Shell left the session');
        });

    // Lock keep-alive is not permission for cold D-Bus activation.
    requireActive();
    waitForSettings();
    admitted = true;
} catch (error) {
    stop(`cannot verify opt-in: ${error.message}`);
}
