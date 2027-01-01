# SPDX-License-Identifier: GPL-2.0-or-later
"""Constrain the reviewed Debian GSConnect payload before publishing it."""
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys

PACKAGE = 'gnome-shell-extension-gsconnect'
UUID = 'gsconnect@andyholmes.github.io'
APP = 'org.gnome.Shell.Extensions.GSConnect'
EXTENSION = Path('usr/share/gnome-shell/extensions') / UUID

# Debian's installed md5sums control member, hashed with SHA-256. A new deb
# needs a fresh review of its files, startup paths and GNOME shell support.
REVIEWED = {
    '62-1+deb13u1': '84e194885da7bab1f9a364c73d2d55a2bee747e22430eaa3930c625671772f13',
    '74-1': '162b1b39a23398d4a94de2a67230626720c2973d7bb4733c72e3112c2225bce9',
}


def patch(root, guard, lock_mode, version, manifest):
    if version not in REVIEWED or hashlib.sha256(manifest).hexdigest() != REVIEWED[version]:
        raise ValueError(f'unreviewed {PACKAGE} payload ({version})')
    checksums = {path: digest for digest, path in (line.split() for line in manifest.decode().splitlines())}

    main_app = Path(f'usr/share/applications/{APP}.desktop')
    prefs_app = Path(f'usr/share/applications/{APP}.Preferences.desktop')
    dbus = Path(f'usr/share/dbus-1/services/{APP}.service')
    daemon = EXTENSION / 'service/daemon.js'
    extension = EXTENSION / 'extension.js'
    preferences = EXTENSION / ('gsconnect-preferences' if version.startswith('62-') else 'gsconnect-preferences.js')
    remove = [EXTENSION / 'prefs.js', EXTENSION / 'service/nativeMessagingHost.js',
              Path('usr/share/nautilus-python/extensions/nautilus-gsconnect.py')]

    for path in [main_app, prefs_app, dbus, daemon, extension, preferences, *remove]:
        file = root / path
        if (file.is_symlink() or not file.is_file() or
                hashlib.md5(file.read_bytes(), usedforsecurity=False).hexdigest() != checksums.get(str(path))):
            raise ValueError(f'changed or missing package file: /{path}')

    def guarded(source, specifier):
        line = f"import '{specifier}';\n"
        if source.startswith('#!'):
            shebang, body = source.split('\n', 1)
            return f'{shebang}\n{line}{body}'
        return line + source

    source = (root / daemon).read_text()
    # The daemon also registers the handlers dynamically; removing the desktop
    # MIME declaration alone would let it add them back on first activation.
    source, count = re.subn(r'    // Ensure our handlers are registered\n.*?\n\n', '', source, flags=re.S)
    if count != 1 or 'add_supports_type' in source:
        raise ValueError('daemon handler registration changed')
    # Forky's GioUnix import was only used for handler registration.
    source = re.sub(r'// DesktopAppInfo is no longer in Gio in GNOME 49\n.*?\n\n', '', source, flags=re.S)
    setup = (root / extension).read_text()
    # In a system extension this upstream call unlinks old files in the home
    # directory. Leave upgrades of manually installed copies to the user.
    setup, count = re.subn(r'^        // If installed as a user extension, this will install the[^\n]*\n'
                           r'(?:        //[^\n]*\n)*        Setup\.installService\(\);\n\n?', '', setup, flags=re.M)
    if count != 1:
        raise ValueError('extension installService call changed')

    init = '        Setup.ensurePermissions();\n'
    if setup.count(init) != 1:
        raise ValueError('extension initialization changed')
    setup = "import {exportLockMode} from './snow-lock-mode.mjs';\n" + setup.replace(
        init, init + '        exportLockMode();\n')

    guard_name = 'snow-opt-in.mjs'
    (root / EXTENSION / guard_name).write_bytes(guard)
    (root / EXTENSION / 'snow-lock-mode.mjs').write_bytes(lock_mode)
    (root / daemon).write_text(guarded(source, f'../{guard_name}'))
    (root / preferences).write_text(guarded((root / preferences).read_text(), f'./{guard_name}'))
    (root / extension).write_text(setup)
    (root / main_app).write_text((root / main_app).read_text().replace(
        'MimeType=x-scheme-handler/sms;x-scheme-handler/tel;\n', ''))
    for path in remove:
        (root / path).unlink()


def main():
    status = subprocess.check_output(['dpkg-query', '-W', '-f=${db:Status-Status} ${Version}', PACKAGE], text=True)
    installed, version = status.split()
    if installed != 'installed':
        raise ValueError(f'{PACKAGE} is not installed')
    sources = Path(os.environ['SRCDIR']) / 'shared/snow/finalize'
    manifest = Path(f'/var/lib/dpkg/info/{PACKAGE}.md5sums').read_bytes()
    patch(Path('/'), (sources / 'gsconnect-guard.mjs').read_bytes(),
          (sources / 'gsconnect-lock-mode.mjs').read_bytes(), version, manifest)
    # Trigger-generated while Debian still declared sms/tel support.
    subprocess.run(['update-desktop-database', '/usr/share/applications'], check=True)
    print(f'Snow GSConnect: guarded {PACKAGE} {version}')


if __name__ == '__main__':
    try:
        main()
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f'Snow GSConnect: {error}')
