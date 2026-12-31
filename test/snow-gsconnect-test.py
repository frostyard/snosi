#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise the patcher and the real GJS gate, not a GNOME desktop or pairing."""
from contextlib import contextmanager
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
LOCK = FINALIZE / 'gsconnect-lock-mode.mjs'
LOCK_INTERFACE = 'org.frostyard.Snow.GSConnect'
LOCK_PATH = '/org/frostyard/Snow/GSConnect'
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
        EXTENSION / 'extension.js': '        Setup.ensurePermissions();\n        // If installed as a user extension, this will install the\n        Setup.installService();\n',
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
            patch(root, GUARD.read_bytes(), LOCK.read_bytes(), ver, sums)
        except ValueError as error:
            assert reason in str(error), error
        else:
            raise AssertionError('accepted changed package')
    (root / service).write_text('Exec=/unguarded\n')
    try:
        patch(root, GUARD.read_bytes(), LOCK.read_bytes(), version, manifest)
    except ValueError as error:
        assert str(service) in str(error), error
    else:
        raise AssertionError('accepted changed activation file')
    (root / service).write_text(files[service])
    patch(root, GUARD.read_bytes(), LOCK.read_bytes(), version, manifest)
    assert (root / service).read_text() == files[service]
    assert (root / daemon).read_text().splitlines() == ['#!/usr/bin/env -S gjs -m', "import '../snow-opt-in.mjs';", 'ORIGINAL']
    assert (root / prefs).read_text().splitlines() == ["import './snow-opt-in.mjs';", 'ORIGINAL']
    assert 'MimeType' not in (root / desktop).read_text()
    extension = (root / EXTENSION / 'extension.js').read_text()
    assert 'installService' not in extension and 'exportLockMode();' in extension
    assert (root / EXTENSION / 'snow-lock-mode.mjs').read_bytes() == LOCK.read_bytes()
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
        <key name="keep-alive-when-locked" type="b"><default>true</default></key>
      </schema>
    </schemalist>''')
    sp.run(['glib-compile-schemas', '--strict', str(root)], check=True)
    os.environ.update(GSETTINGS_SCHEMA_DIR=str(root), GSETTINGS_BACKEND='keyfile', XDG_CONFIG_HOME=str(root))
    stub = root / 'listener.mjs'
    stub.write_text(f'''import '{GUARD.as_uri()}';
        import Gio from 'gi://Gio';
        import GLib from 'gi://GLib';
        const listener = new Gio.SocketService();
        listener.add_address(Gio.UnixSocketAddress.new(ARGV[0]),
            Gio.SocketType.STREAM, Gio.SocketProtocol.DEFAULT, null);
        print('listening');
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
    lock_interface = Gio.DBusNodeInfo.new_for_xml(f'''<node>
        <interface name="{LOCK_INTERFACE}">
          <method name="GetLocked"><arg type="b" direction="out"/></method>
        </interface>
    </node>''').interfaces[0]
    locked = False
    lock_reads = 0
    extension_reads = 0
    lock_readable = True
    info = {'state': GLib.Variant('d', 1), 'path': GLib.Variant('s', f'/{EXTENSION}')}

    def reply(_conn, _sender, _path, _iface, _method, parameters, invocation):
        nonlocal extension_reads
        extension_reads += 1
        assert parameters.unpack() == (UUID,)
        invocation.return_value(GLib.Variant('(a{sv})', (info,)))

    def reply_lock(_conn, _sender, _path, _iface, _method, _parameters, invocation):
        nonlocal lock_reads
        lock_reads += 1
        if not lock_readable:
            invocation.return_dbus_error(f'{LOCK_INTERFACE}.Unavailable', 'lock mode unavailable')
        else:
            invocation.return_value(GLib.Variant('(b)', (locked,)))

    def state(value):
        info['state'] = GLib.Variant('d', value)
        bus.emit_signal(None, '/org/gnome/Shell', 'org.gnome.Shell.Extensions',
                        'ExtensionStateChanged', GLib.Variant('(sa{sv})', (UUID, info)))

    def lock(value):
        nonlocal locked
        locked = value
        bus.emit_signal(None, LOCK_PATH, LOCK_INTERFACE, 'LockChanged', GLib.Variant('(b)', (value,)))

    def wait(condition, timeout=5):
        until = time.monotonic() + timeout
        while time.monotonic() < until:
            while context.pending():
                context.iteration(False)
            if condition():
                return
            time.sleep(.01)
        raise AssertionError('timed out waiting for fixture')

    def start(address):
        return sp.Popen(['gjs', '-m', stub, address], stdout=sp.PIPE, stderr=sp.PIPE, text=True)

    def connects(address):
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(1)
            client.connect(str(address))

    @contextmanager
    def listening():
        # A unique Unix socket cannot be taken over by another test after exit.
        with tempfile.TemporaryDirectory(dir=root) as directory:
            address = Path(directory) / 'listener'
            with start(address) as process:
                try:
                    wait(lambda: select.select([process.stdout], [], [], 0)[0])
                    assert process.stdout.readline() == 'listening\n', process.stderr.read()
                    connects(address)
                    yield process, address
                finally:
                    if process.poll() is None:
                        process.kill()

    def stopped(process, address, reason):
        wait(lambda: process.poll() is not None)
        assert process.returncode == 1 and reason in process.stderr.read()
        try:
            connects(address)
        except ConnectionRefusedError:
            pass
        else:
            raise AssertionError('listener remained open')

    def off(message, timeout=5):
        with start(root / 'off') as process:
            try:
                wait(lambda: process.poll() is not None, timeout)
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
    off('cannot verify opt-in')  # no desktop Shell, even with default settings
    set_value(shell, 'enabled-extensions', opted_in)
    off('cannot verify opt-in')  # settings alone do not authorize a start
    bus.register_object('/org/gnome/Shell', interface, reply, None, None)
    bus.register_object(LOCK_PATH, lock_interface, reply_lock, None, None)
    owned = []
    owner = Gio.bus_own_name_on_connection(bus, 'org.gnome.Shell', Gio.BusNameOwnerFlags.NONE,
                                  lambda *_: owned.append(True), None)
    wait(lambda: owned)
    info['path'] = GLib.Variant('s', f'/old/user/copy/{UUID}')
    off('image extension is not active')
    info['path'] = GLib.Variant('s', f'/{EXTENSION}')
    info['state'] = GLib.Variant('d', 2)
    off('image extension is not active')
    info['state'] = GLib.Variant('d', 1)

    # Shell is already ACTIVE but the other process does not yet see the
    # Shell or tile write. Exercise each delayed key before allowing startup.
    for index, (settings, key, denied, allowed) in enumerate([
        (shell, 'enabled-extensions', empty, opted_in),
        (gsconnect, 'enabled', no, yes),
    ]):
        set_value(settings, key, denied)
        address = root / f'delayed-{index}'
        before = extension_reads
        with start(address) as process:
            try:
                wait(lambda: extension_reads > before)
                # Round-trip an ACTIVE event through the waiting main loop
                # before delivering the delayed write.
                state(1)
                wait(lambda: extension_reads >= before + 2)
                assert process.poll() is None and not address.exists()
                set_value(settings, key, allowed)
                wait(lambda: select.select([process.stdout], [], [], 0)[0])
                assert process.stdout.readline() == 'listening\n', process.stderr.read()
                connects(address)
                assert extension_reads >= before + 3
                set_value(settings, key, denied)
                stopped(process, address, 'disabled in this session')
            finally:
                if process.poll() is None:
                    process.kill()
        set_value(settings, key, allowed)

    # ACTIVE without agreeing settings is never enough, even after waiting.
    set_value(gsconnect, 'enabled', no)
    off('disabled in this session', timeout=15)  # allow the ten-second guard wait
    before = extension_reads
    address = root / 'inactive-while-waiting'
    with start(address) as process:
        try:
            wait(lambda: extension_reads > before)
            state(2)
            wait(lambda: process.poll() is not None)
            stdout, stderr = process.communicate()
            assert process.returncode == 1 and not stdout and not address.exists(), (stdout, stderr)
            assert 'the image extension is not active' in stderr
        finally:
            if process.poll() is None:
                process.kill()
    state(1)
    set_value(gsconnect, 'enabled', yes)

    def keep_through_lock(address):
        before = lock_reads
        lock(True)
        state(2)
        wait(lambda: lock_reads > before)
        connects(address)

    # Real off switches must still close the listener during the lock exception.
    for settings, key, denied, restored, reason in [
        (shell, 'enabled-extensions', empty, opted_in, 'disabled in this session'),
        (shell, 'disabled-extensions', opted_in, empty, 'disabled in this session'),
        (shell, 'disable-user-extensions', yes, no, 'disabled in this session'),
        (gsconnect, 'enabled', no, yes, 'disabled in this session'),
        (gsconnect, 'keep-alive-when-locked', no, yes, 'keep-alive while locked is disabled'),
    ]:
        with listening() as (process, address):
            keep_through_lock(address)
            set_value(settings, key, denied)
            stopped(process, address, reason)
            off('the image extension is not active')
        lock(False)
        state(1)
        set_value(settings, key, restored)

    with listening() as (process, address):
        keep_through_lock(address)
        off('the image extension is not active')  # no new daemon on the lock screen
        lock(False)
        state(8)  # unlock arrives before the extension is active
        state(1)
        connects(address)
        state(2)  # now inactive *outside* the lock screen
        stopped(process, address, 'the image extension is no longer active')

    state(1)
    with listening() as (process, address):
        keep_through_lock(address)
        lock(False)
        stopped(process, address, 'did not reactivate after unlock')

    state(1)
    set_value(gsconnect, 'keep-alive-when-locked', no)
    with listening() as (process, address):
        lock(True)
        state(2)
        stopped(process, address, 'the image extension is no longer active')
    lock(False)
    state(1)
    set_value(gsconnect, 'keep-alive-when-locked', yes)

    with listening() as (process, address):
        lock_readable = False
        lock(True)
        state(2)
        stopped(process, address, 'cannot verify opt-in')
    lock_readable = True
    lock(False)
    state(1)

    with listening() as (process, address):
        keep_through_lock(address)
        state(3)  # ERROR is not temporary lock deactivation
        stopped(process, address, 'the image extension is no longer active')
    lock(False)
    state(1)

    with listening() as (process, address):
        Gio.bus_unown_name(owner)
        stopped(process, address, 'GNOME Shell left the session')


with tempfile.TemporaryDirectory(prefix='snow-gsconnect-') as scratch:
    if sys.argv[1:] == ['--session']:
        runtime_fixture(Path(scratch))
    else:
        patch_fixture(Path(scratch))
        sp.run(['dbus-run-session', '--', sys.executable, __file__, '--session'], check=True, timeout=45)
        print('Snow GSConnect patch and session gate fixtures passed')
