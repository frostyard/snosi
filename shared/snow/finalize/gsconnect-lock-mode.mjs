// SPDX-License-Identifier: GPL-2.0-or-later
// Runs inside Shell, including during temporary extension deactivation.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

let exported;
export function exportLockMode() {
    if (exported)
        return;

    function getLocked() {
        return Main.sessionMode.currentMode === 'unlock-dialog' && Main.sessionMode.isLocked;
    }

    exported = Gio.DBusExportedObject.wrapJSObject(`<node>
        <interface name="org.frostyard.Snow.GSConnect">
            <method name="GetLocked"><arg type="b" direction="out"/></method>
            <signal name="LockChanged"><arg type="b"/></signal>
        </interface>
    </node>`, {GetLocked: getLocked});
    exported.export(Gio.DBus.session, '/org/frostyard/Snow/GSConnect');
    let last = getLocked();
    Main.sessionMode.connect('updated', () => {
        const locked = getLocked();
        if (locked !== last) {
            last = locked;
            exported.emit_signal('LockChanged', new GLib.Variant('(b)', [locked]));
        }
    });
    // Deliberately keep this read-only object exported when disable() runs:
    // Shell disables extensions in unlock-dialog, including this one.
}
