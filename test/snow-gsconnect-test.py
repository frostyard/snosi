#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise the patcher and the real GJS gate, not a GNOME desktop or pairing."""
import hashlib
import os
from pathlib import Path
import runpy
import select
import socket
import subprocess as sp
import sys
import tempfile
import time

from gi.repository import Gio, GLib

ROOT = Path(__file__).resolve().parents[1]
FINALIZE = ROOT / 'shared/snow/finalize'
GUARD = FINALIZE / 'gsconnect-guard.mjs'
UUID = 'gsconnect@andyholmes.github.io'
APP = 'org.gnome.Shell.Extensions.GSConnect'
EXTENSION = Path('usr/share/gnome-shell/extensions') / UUID


def patch_fixture(root):
    finalizer = runpy.run_path(str(FINALIZE / 'gsconnect-package.py'))
    version = '74-1'
    service = Path(f'usr/share/dbus-1/services/{APP}.service')
    desktop = Path(f'usr/share/applications/{APP}.desktop')
    provider = Path('usr/share/nautilus-python/extensions/nautilus-gsconnect.py')
    native = EXTENSION / 'service/nativeMessagingHost.js'
    daemon = EXTENSION / 'service/daemon.js'
    prefs = EXTENSION / 'gsconnect-preferences.js'
    files = {
        desktop: 'NoDisplay=true\nMimeType=x-scheme-handler/sms;x-scheme-handler/tel;\n',
        desktop.with_name(f'{APP}.Preferences.desktop'): f'NoDisplay=true\nExec=gapplication action {APP} preferences\n',
        service: f'Exec=/{daemon}\n',
        daemon: '#!/usr/bin/env -S gjs -m\n    // Ensure our handlers are registered\n    add_supports_type();\n\nORIGINAL\n',
        EXTENSION / 'extension.js': '        // If installed as a user extension, this will install the\n        Setup.installService();\n',
        EXTENSION / 'prefs.js': 'Setup.installService();\n',
        prefs: 'ORIGINAL\n',
        provider: 'provider\n',
        native: 'native\n',
    }
    for path, contents in files.items():
        (root / path).parent.mkdir(parents=True, exist_ok=True)
        (root / path).write_text(contents)
    manifest = ''.join(f'{hashlib.md5(contents.encode(), usedforsecurity=False).hexdigest()}  {path}\n'
                       for path, contents in files.items()).encode()
    finalizer['REVIEWED'][version] = hashlib.sha256(manifest).hexdigest()
    patch = finalizer['patch']
    for ver, sums, reason in [('75-1', manifest, 'unreviewed'), (version, manifest + b'\n', 'unreviewed')]:
        try:
            patch(root, GUARD.read_bytes(), ver, sums)
        except ValueError as error:
            assert reason in str(error), error
        else:
            raise AssertionError('accepted changed package')
    (root / service).write_text('Exec=/unguarded\n')
    try:
        patch(root, GUARD.read_bytes(), version, manifest)
    except ValueError as error:
        assert str(service) in str(error), error
    else:
        raise AssertionError('accepted changed activation file')
    (root / service).write_text(files[service])
    patch(root, GUARD.read_bytes(), version, manifest)
    assert (root / service).read_text() == files[service]
    assert (root / daemon).read_text().splitlines() == ['#!/usr/bin/env -S gjs -m', "import '../snow-opt-in.mjs';", 'ORIGINAL']
    assert (root / prefs).read_text().splitlines() == ["import './snow-opt-in.mjs';", 'ORIGINAL']
    assert 'MimeType' not in (root / desktop).read_text()
    assert 'installService' not in (root / EXTENSION / 'extension.js').read_text()
    assert not any((root / p).exists() for p in (provider, native, EXTENSION / 'prefs.js'))


def runtime_fixture(root):
    (root / 'schemas.gschema.xml').write_text(f'''<schemalist>
      <schema id="org.gnome.shell" path="/org/gnome/shell/">
        <key name="enabled-extensions" type="as"><default>[]</default></key>
        <key name="disabled-extensions" type="as"><default>[]</default></key>
        <key name="disable-user-extensions" type="b"><default>false</default></key>
      </schema>
      <schema id="{APP}" path="/org/gnome/shell/extensions/gsconnect/">
        <key name="enabled" type="b"><default>true</default></key>
      </schema>
    </schemalist>''')
    sp.run(['glib-compile-schemas', '--strict', str(root)], check=True)
    os.environ.update(GSETTINGS_SCHEMA_DIR=str(root), GSETTINGS_BACKEND='keyfile', XDG_CONFIG_HOME=str(root))
    stub = root / 'listener.mjs'
    stub.write_text(f'''import '{GUARD.as_uri()}';
        import Gio from 'gi://Gio';
        import GLib from 'gi://GLib';
        const listener = new Gio.SocketService();
        print(listener.add_any_inet_port(null));
        new GLib.MainLoop(null, false).run();
    ''')
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    context = GLib.MainContext.default()
    interface = Gio.DBusNodeInfo.new_for_xml('''<node>
        <interface name="org.gnome.Shell.Extensions">
          <method name="GetExtensionInfo">
            <arg type="s" direction="in"/><arg type="a{sv}" direction="out"/>
          </method>
        </interface>
    </node>''').interfaces[0]
    info = {'state': GLib.Variant('d', 1), 'path': GLib.Variant('s', f'/{EXTENSION}')}

    def reply(_conn, _sender, _path, _iface, _method, parameters, invocation):
        assert parameters.unpack() == (UUID,)
        invocation.return_value(GLib.Variant('(a{sv})', (info,)))

    def wait(condition):
        until = time.monotonic() + 5
        while time.monotonic() < until:
            while context.pending():
                context.iteration(False)
            if condition():
                return
            time.sleep(.01)
        raise AssertionError('timed out waiting for fixture')

    def start():
        return sp.Popen(['gjs', '-m', stub], stdout=sp.PIPE, stderr=sp.PIPE, text=True)

    def off(message):
        with start() as process:
            try:
                wait(lambda: process.poll() is not None)
                stdout, stderr = process.communicate()
                assert process.returncode == 1 and not stdout and message in stderr, (stdout, stderr)
            finally:
                if process.poll() is None:
                    process.kill()

    shell = Gio.Settings.new('org.gnome.shell')
    gsconnect = Gio.Settings.new(APP)
    def set_value(settings, key, value):
        assert settings.set_value(key, value), key
        Gio.Settings.sync()

    opted_in = GLib.Variant('as', [UUID])
    empty = GLib.Variant('as', [])
    yes, no = GLib.Variant('b', True), GLib.Variant('b', False)
    off('disabled in this session')
    set_value(shell, 'enabled-extensions', opted_in)
    off('cannot verify opt-in')  # settings alone do not authorize a start
    bus.register_object('/org/gnome/Shell', interface, reply, None, None)
    owned = []
    Gio.bus_own_name_on_connection(bus, 'org.gnome.Shell', Gio.BusNameOwnerFlags.NONE,
                                  lambda *_: owned.append(True), None)
    wait(lambda: owned)
    info['path'] = GLib.Variant('s', f'/old/user/copy/{UUID}')
    off('image extension is not active')
    info['path'] = GLib.Variant('s', f'/{EXTENSION}')
    info['state'] = GLib.Variant('d', 2)
    off('image extension is not active')
    info['state'] = GLib.Variant('d', 1)

    for settings, key, denied, restored in [
        (shell, 'enabled-extensions', empty, opted_in),
        (shell, 'disabled-extensions', opted_in, empty),
        (shell, 'disable-user-extensions', yes, no),
        (gsconnect, 'enabled', no, yes),
    ]:
        with start() as process:
            try:
                wait(lambda: select.select([process.stdout], [], [], 0)[0])
                line = process.stdout.readline()
                assert line, process.stderr.read()
                address = ('127.0.0.1', int(line))
                with socket.create_connection(address, timeout=1):
                    pass
                set_value(settings, key, denied)
                wait(lambda: process.poll() is not None)
                assert process.returncode == 1 and 'disabled in this session' in process.stderr.read()
                try:
                    with socket.create_connection(address, timeout=1):
                        raise AssertionError('listener remained open after opt-out')
                except ConnectionRefusedError:
                    pass
                off('disabled in this session')
            finally:
                if process.poll() is None:
                    process.kill()
        set_value(settings, key, restored)


with tempfile.TemporaryDirectory(prefix='snow-gsconnect-') as scratch:
    if sys.argv[1:] == ['--session']:
        runtime_fixture(Path(scratch))
    else:
        patch_fixture(Path(scratch))
        sp.run(['dbus-run-session', '--', sys.executable, __file__, '--session'], check=True, timeout=45)
        print('Snow GSConnect patch and session gate fixtures passed')
