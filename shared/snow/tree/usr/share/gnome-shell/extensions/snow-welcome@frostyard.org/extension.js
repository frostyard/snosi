// SPDX-License-Identifier: GPL-2.0-or-later
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const WELCOME_APP_ID = 'org.frostyard.ChairLift.FirstRun';

export default class SnowWelcome extends Extension {
    enable() {
        this._mapId = global.window_manager.connect('map', (_wm, actor) => {
            if (!Main.layoutManager._startingUp)
                this._present(actor.meta_window);
        });
        if (Main.layoutManager._startingUp) {
            this._startupId = Main.layoutManager.connect('startup-complete', () => {
                this._disconnectStartup();
                this._checkExistingWindows();
            });
        } else {
            this._checkExistingWindows();
        }
    }

    _checkExistingWindows() {
        // The overview hides the window group, so an existing window's
        // Clutter actor can be unmapped even after Mutter emitted 'map'.
        for (const actor of global.get_window_actors()) {
            if (this._present(actor.meta_window))
                break;
        }
    }

    _present(window) {
        // The first-run binary has a distinct app ID from ordinary ChairLift.
        if (window?.get_gtk_application_id() !== WELCOME_APP_ID &&
            window?.get_wm_class() !== WELCOME_APP_ID)
            return false;

        // Stop watching after a match until the extension is enabled again.
        this.disable();
        if (Main.overview.visible)
            Main.activateWindow(window);
        return true;
    }

    _disconnectStartup() {
        if (this._startupId) {
            Main.layoutManager.disconnect(this._startupId);
            this._startupId = 0;
        }
    }

    disable() {
        this._disconnectStartup();
        if (this._mapId) {
            global.window_manager.disconnect(this._mapId);
            this._mapId = 0;
        }
    }
}
