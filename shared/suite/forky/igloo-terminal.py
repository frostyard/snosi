#!/usr/bin/python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Wire native Igloo into the staged Forky Snow/Snowfield desktop."""

import os
from pathlib import Path
import subprocess
import sys


IGLOO = "/usr/bin/igloo-terminal"
PTYXIS = "/usr/bin/ptyxis"
LOGOMENU_SCHEMA = "org.gnome.shell.extensions.logo-menu.gschema.xml"


def replace_one(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"expected one occurrence of {old!r}; check the staged input version")
    return text.replace(old, new, 1)


def stage(root):
    share = root / "usr/share"
    apps = share / "applications"
    igloo = apps / "org.frostyard.Igloo.desktop"
    legacy = apps / "org.gnome.Ptyxis.desktop"
    legacy_bin = root / PTYXIS.lstrip("/")
    native_bin = root / IGLOO.lstrip("/")
    brew = apps / "bbrew.desktop"
    menu = share / "gnome-shell/extensions/logomenu@aryan_k"
    extension = menu / "extension.js"
    extension_schema = menu / "schemas" / LOGOMENU_SCHEMA
    system_schema = share / "glib-2.0/schemas" / LOGOMENU_SCHEMA
    provider = share / "nautilus-python/extensions/igloo-nautilus.py"

    for path in (legacy, legacy_bin, share / "dbus-1/services/org.gnome.Ptyxis.service"):
        if path.exists() or path.is_symlink():
            raise ValueError(f"refusing to replace existing Ptyxis payload: {path}")
    if not native_bin.is_file() or not os.access(native_bin, os.X_OK) or not provider.is_file():
        raise ValueError("missing Igloo executable or its packaged Files menu provider")

    desktop = igloo.read_text()
    if "NoDisplay=" in desktop or "StartupWMClass=" in desktop:
        raise ValueError("check the native Igloo desktop entry")
    # Keep the old desktop ID so default AND explicitly pinned favorites
    # follow their booted image. StartupWMClass matches Igloo's Wayland app
    # ID. Disable D-Bus activation on the alias, not on the canonical entry.
    visible = replace_one(desktop, "\nExec=igloo-terminal\n", f"\nExec={IGLOO}\n")
    visible = replace_one(visible, "\nDBusActivatable=true\n",
                          "\nDBusActivatable=false\nStartupWMClass=org.frostyard.Igloo\n")
    hidden = replace_one(desktop, "[Desktop Entry]\n", "[Desktop Entry]\nNoDisplay=true\n")

    code = replace_one(extension.read_text(), "_('Ptyxis')", "_('Terminal')")
    schema = extension_schema.read_text()
    if system_schema.read_text() != schema:
        raise ValueError("Logomenu schema copies must match before patching")
    schema = replace_one(schema, '<default>"ptyxis --new-window"</default>',
                         f'<default>"{IGLOO} --new-window"</default>')
    schema = replace_one(schema, f'<default>"{PTYXIS} -s -T ', f'<default>"{IGLOO} -s -T ')
    brew_desktop = replace_one(brew.read_text(), f"\nExec={PTYXIS} -s -T ",
                               f"\nExec={IGLOO} -s -T ")

    # GNOME loads the compiled schema bundled with the extension. The main
    # image finalizer compiles system_schema along with the other schemas.
    extension_schema.write_text(schema)
    subprocess.run(["glib-compile-schemas", "--strict", extension_schema.parent], check=True)
    system_schema.write_text(schema)
    extension.write_text(code)
    brew.write_text(brew_desktop)
    legacy.write_text(visible)
    igloo.write_text(hidden)
    # Existing custom shortcuts, explicit old Logomenu commands and a
    # carried-forward x-terminal-emulator alternative can still name ptyxis.
    # Keep those values untouched; the real binary returns on rollback.
    legacy_bin.symlink_to(native_bin.name)


if __name__ == "__main__":
    if sys.argv[1:] != ["final"] or os.environ.get("RELEASE") != "forky" or not Path("/work/config.json").is_file():
        sys.exit("Run only as the matched Forky mkosi post-installation hook")
    stage(Path("/"))
