// SPDX-License-Identifier: LGPL-2.1-or-later
// mkosi runs this in the assembled image, after the schema compilation.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import System from 'system';

// A scratch root can be passed by the non-root fixture test.
const root = ARGV[0] ?? '';
const extensions = `${root}/usr/share/gnome-shell/extensions`;
// `intuneme extension install` installs the extension per user, not in the image.
const optional = 'intuneme@frostyard.org';
const optIn = 'gsconnect@andyholmes.github.io';

function shellVersion() {
    const query = Gio.Subprocess.new([
        'dpkg-query', `--admindir=${root}/var/lib/dpkg`, '-W',
        '-f=${db:Status-Status} ${Version}', 'gnome-shell',
    ], Gio.SubprocessFlags.STDOUT_PIPE);
    const [, output] = query.communicate_utf8(null, null);
    const match = /^installed ((?:\d+:)?(\d+)[.~]\S+)$/.exec(output);
    if (!query.get_successful() || !match)
        throw new Error('cannot determine the installed gnome-shell package version');
    return {version: match[1], major: match[2]};
}

function enabledExtensions() {
    // Read the compiled factory default, not a user or system dconf database.
    const schemas = Gio.SettingsSchemaSource.new_from_directory(
        `${root}/usr/share/glib-2.0/schemas`, null, false);
    const schema = schemas.lookup('org.gnome.shell', false);
    const enabled = schema?.get_key('enabled-extensions').get_default_value().deep_unpack();
    if (!enabled?.length)
        throw new Error('missing or empty org.gnome.shell enabled-extensions factory default');
    return enabled;
}

function checkExtension(uuid, major) {
    if (!/^[\w.\-]+@[\w.\-]+$/.test(uuid))
        throw new Error('invalid extension UUID in the factory default');
    const dir = `${extensions}/${uuid}`;
    if (uuid === optional && !GLib.file_test(dir, GLib.FileTest.EXISTS)) {
        print(`gnome-extensions: ${uuid} is installed per user by the intuneme CLI`);
        return;
    }
    if (!GLib.file_test(`${dir}/extension.js`, GLib.FileTest.IS_REGULAR))
        throw new Error('missing extension.js');
    if (!GLib.file_test(`${dir}/metadata.json`, GLib.FileTest.IS_REGULAR))
        throw new Error('missing metadata.json');
    const [, bytes] = Gio.File.new_for_path(`${dir}/metadata.json`).load_contents(null);
    const metadata = JSON.parse(new TextDecoder().decode(bytes));
    if (metadata?.uuid !== uuid)
        throw new Error('metadata.json UUID does not match the expected UUID');
    const versions = metadata['shell-version'];
    if (!Array.isArray(versions) || !versions.includes(major))
        throw new Error(`metadata.json does not list GNOME Shell ${major} (shell-version: ${JSON.stringify(versions)})`);
    print(`gnome-extensions: ${uuid} supports GNOME Shell ${major}`);
}

function main() {
    const {version, major} = shellVersion();
    print(`gnome-extensions: installed gnome-shell ${version} (major ${major})`);
    const enabled = enabledExtensions();
    if (enabled.includes(optIn))
        throw new Error(`${optIn} must not be factory-enabled`);
    let failed = false;
    for (const uuid of [...enabled, optIn]) {
        try {
            checkExtension(uuid, major);
        } catch (error) {
            printerr(`gnome-extensions: ${uuid}: ${error.message}`);
            failed = true;
        }
    }
    return failed ? 1 : 0;
}

try {
    System.exit(main());
} catch (error) {
    printerr(`gnome-extensions: ${error.message}`);
    System.exit(1);
}
