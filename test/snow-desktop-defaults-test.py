#!/usr/bin/python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Check Snow's terminal launcher, shortcut and file-sorting defaults."""

import ast
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


REPO = Path(__file__).resolve().parents[1]
SYSTEM_SCHEMAS = Path("/usr/share/glib-2.0/schemas")
OVERRIDE = REPO / "shared/snow/tree/usr/share/glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override"
SHARED_KEYFILES = REPO / "shared/snow/tree/etc/dconf/db/distro.d"
SUITE_KEYFILES = {
    "trixie": REPO / "shared/suite/trixie/snow-tree/etc/dconf/db/distro.d",
    "forky": REPO / "shared/suite/forky/snow-tree/etc/dconf/db/distro.d",
}
DCONF_TREES = (
    REPO / "shared/snow/tree/etc/dconf",
    REPO / "shared/suite/trixie/snow-tree/etc/dconf",
    REPO / "shared/suite/forky/snow-tree/etc/dconf",
)
SCHEMA_NAMES = (
    "org.gnome.desktop.app-folders.gschema.xml",
    "org.gnome.desktop.background.gschema.xml",
    "org.gnome.desktop.interface.gschema.xml",
    "org.gnome.desktop.search-providers.gschema.xml",
    "org.gnome.desktop.wm.preferences.gschema.xml",
    "org.gnome.shell.gschema.xml",
    "org.gtk.Settings.FileChooser.gschema.xml",
    "org.gtk.gtk4.Settings.FileChooser.gschema.xml",
)
SORT_SCHEMAS = (
    "org.gtk.Settings.FileChooser",
    "org.gtk.gtk4.Settings.FileChooser",
)
TERMINAL_PATH = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/snow-terminal/"
PERSONAL_PATH = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/personal/"
MEDIA_KEYS_PATH = "/org/gnome/settings-daemon/plugins/media-keys/"
EXPECTED_COMMANDS = {
    "trixie": "/usr/bin/ptyxis --new-window",
    "forky": "/usr/bin/igloo-terminal --new-window",
}


def run(command, env=None):
    return subprocess.check_output(command, env=env, text=True).strip()


def read_array(value):
    if value.startswith("@as "):
        value = value[4:]
    return ast.literal_eval(value)


def read_setting(env, schema, key):
    return run(["gsettings", "get", schema, key], env)


def read_dconf(env, path):
    return run(["dconf", "read", path], env)


def compile_database(database, sources):
    subprocess.run(["dconf", "compile", str(database), str(sources)], check=True)


def copy_keyfiles(sources, *directories):
    sources.mkdir()
    for directory in directories:
        assert directory.is_dir(), f"missing dconf keyfile directory: {directory}"
        for source in sorted(directory.iterdir()):
            if source.is_file():
                target = sources / source.name
                assert not target.exists(), f"duplicate dconf keyfile name: {source.name}"
                shutil.copyfile(source, target)


def write_profile(root, name, databases):
    profile = root / f"profile-{name}"
    profile.write_text("".join(f"file-db:{database}\n" for database in databases))
    return profile


def environment(root, schemas, profile):
    return {
        **os.environ,
        "DCONF_PROFILE": str(profile),
        "GSETTINGS_BACKEND": "dconf",
        "GSETTINGS_SCHEMA_DIR": str(schemas),
        "XDG_CONFIG_HOME": str(root / "config"),
    }


def check_terminal_search(root):
    trixie = REPO / "shared/suite/trixie"
    hook = trixie / "ptyxis-launcher.postinst"
    config = (trixie / "snow.conf").read_text()
    assert config.startswith("[Match]\nRelease=trixie\n\n")
    assert f"PostInstallationScripts=%D/{hook.relative_to(REPO)}\n" in config

    share = root / "usr/share"
    apps = share / "applications"
    apps.mkdir(parents=True)
    terminal = "org.gnome.Ptyxis.desktop"
    lodge = "org.frostyard.Lodge.desktop"
    desktop = apps / terminal
    launch_fields = (
        "Type=Application\nExec=/bin/true\nIcon=org.gnome.Ptyxis\n"
        "DBusActivatable=true\nCategories=System;TerminalEmulator;\n"
        "Keywords=terminal;ptyxis;\nActions=new-window;\n\n"
        "[Desktop Action new-window]\nName=New Window\nName[fa]=پنجرهٔ جدید\nExec=/bin/true\n"
    )
    desktop.write_text(
        "[Desktop Entry]\nName[fa]=چنبره\nName[es]=Ptyxis\nName=Ptyxis\n"
        "GenericName[fa]=پایانه\nGenericName=Terminal\n" + launch_fields,
        encoding="utf-8",
    )
    (apps / lodge).write_text(
        "[Desktop Entry]\nType=Application\nName=Lodge\nExec=/bin/true\n"
        "GenericName=Terminal Setup\nKeywords=terminal;shell;setup;\n"
    )
    env = {
        **os.environ,
        "XDG_DATA_HOME": str(root / "empty"),
        "XDG_DATA_DIRS": str(share),
        "LC_ALL": "C.UTF-8",
    }
    probe = """
        const Gio = imports.gi.Gio;
        const [query, id] = ARGV;
        print(JSON.stringify([Gio.DesktopAppInfo.search(query),
                              Gio.DesktopAppInfo.new(id).get_display_name()]));
    """

    def search(query, language=""):
        return json.loads(run(["gjs", "-c", probe, query, terminal], {**env, "LANGUAGE": language}))

    groups, name = search("Terminal")
    assert groups and set(groups[0]) == {terminal, lodge}, groups
    assert name == "Ptyxis", name

    subprocess.run([str(hook)], env={**env, "BUILDROOT": str(root)}, check=True)
    assert desktop.read_text(encoding="utf-8") == (
        "[Desktop Entry]\nName[fa]=پایانه\nGenericName[fa]=پایانه\n"
        "Name=Terminal\nGenericName=Terminal\n" + launch_fields
    )
    assert search("Terminal") == [[[terminal], [lodge]], "Terminal"]
    assert search("پایانه", "fa") == [[[terminal]], "پایانه"]
    assert search("Terminal", "es") == [[[terminal], [lodge]], "Terminal"]


def main():
    for tool in ("dconf", "glib-compile-schemas", "gsettings", "gjs"):
        if shutil.which(tool) is None:
            raise SystemExit(f"{tool} is required (install dconf-cli, libglib2.0-bin and gjs)")
    for name in SCHEMA_NAMES:
        if not (SYSTEM_SCHEMAS / name).is_file():
            raise SystemExit(
                f"missing schema: {SYSTEM_SCHEMAS / name} "
                "(install the GNOME and GTK common schema packages)"
            )

    override = OVERRIDE.read_text()
    assert "[org.gtk.Settings.FileChooser]" in override
    assert "[org.gtk.gtk4.Settings.FileChooser]" not in override, \
        "GTK 4 already defaults to folders first and needs no redundant override"
    gtk4_schema = (SYSTEM_SCHEMAS / "org.gtk.gtk4.Settings.FileChooser.gschema.xml").read_text()
    assert re.search(
        r'<key type="b" name="sort-directories-first">\s*<default>true</default>',
        gtk4_schema,
    ), "GTK 4 must retain its stock folders-first default"

    trixie_packages = (REPO / "shared/packages/snow/trixie.conf").read_text()
    assert re.search(r"^Packages=ptyxis$", trixie_packages, re.MULTILINE), \
        "Trixie Snow must select the terminal named by its factory shortcut"

    binding_files = []
    for tree in DCONF_TREES:
        if not tree.is_dir():
            continue
        for keyfile in tree.rglob("*"):
            if keyfile.is_file() and re.search(r"^binding=", keyfile.read_text(), re.MULTILINE):
                binding_files.append(keyfile.relative_to(REPO).as_posix())
    assert sorted(binding_files) == sorted(
        (SUITE_KEYFILES[suite] / "02-snow-terminal").relative_to(REPO).as_posix()
        for suite in SUITE_KEYFILES
    ), binding_files

    with tempfile.TemporaryDirectory(prefix="snow-desktop-defaults-") as temp:
        root = Path(temp)
        check_terminal_search(root)
        schemas = root / "schemas"
        schemas.mkdir()
        for name in SCHEMA_NAMES:
            shutil.copyfile(SYSTEM_SCHEMAS / name, schemas / name)
        for enums in SYSTEM_SCHEMAS.glob("*.enums.xml"):
            shutil.copyfile(enums, schemas / enums.name)
        shutil.copyfile(OVERRIDE, schemas / OVERRIDE.name)
        subprocess.run(["glib-compile-schemas", "--strict", str(schemas)], check=True)

        databases = root / "db"
        databases.mkdir()
        suite_envs = {}
        for suite, suite_keyfiles in SUITE_KEYFILES.items():
            sources = root / f"{suite}-sources"
            copy_keyfiles(sources, SHARED_KEYFILES, suite_keyfiles)
            database = databases / suite
            compile_database(database, sources)
            profile = write_profile(root, suite, [database])
            env = environment(root, schemas, profile)
            suite_envs[suite] = env

            assert read_array(read_dconf(env, MEDIA_KEYS_PATH + "custom-keybindings")) == [TERMINAL_PATH]
            assert read_dconf(env, TERMINAL_PATH + "name") == repr("Terminal")
            assert read_dconf(env, TERMINAL_PATH + "command") == repr(EXPECTED_COMMANDS[suite])
            assert read_dconf(env, TERMINAL_PATH + "binding") == repr("<Control><Alt>t")
            # No stored user values: new accounts get folders first in both schemas.
            for schema in SORT_SCHEMAS:
                assert read_setting(env, schema, "sort-directories-first") == "true", \
                    f"{suite} {schema} does not default to folders first"

        custom_sources = root / "custom-sources"
        custom_sources.mkdir()
        (custom_sources / "01-personal").write_text(
            "[org/gtk/settings/file-chooser]\n"
            "sort-directories-first=false\n\n"
            "[org/gtk/gtk4/settings/file-chooser]\n"
            "sort-directories-first=false\n\n"
            "[org/gnome/settings-daemon/plugins/media-keys]\n"
            f"custom-keybindings=['{PERSONAL_PATH}']\n\n"
            "[org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/personal]\n"
            "name='Personal'\n"
            "command='/usr/bin/true'\n"
            "binding='<Control><Alt>p'\n"
        )
        custom_database = databases / "custom"
        compile_database(custom_database, custom_sources)

        for suite in suite_envs:
            distro_database = databases / suite
            profile = write_profile(root, f"{suite}-custom", [custom_database, distro_database])
            env = environment(root, schemas, profile)
            # Stored values model an account that already opened Files; they win unchanged.
            for schema in SORT_SCHEMAS:
                assert read_setting(env, schema, "sort-directories-first") == "false", \
                    f"{suite} overwrote the user's {schema} sort choice"
            assert read_array(read_dconf(env, MEDIA_KEYS_PATH + "custom-keybindings")) == [PERSONAL_PATH], \
                f"{suite} merged its factory shortcut into the user's list"
            assert read_dconf(env, PERSONAL_PATH + "name") == repr("Personal")
            assert read_dconf(env, PERSONAL_PATH + "command") == repr("/usr/bin/true")
            assert read_dconf(env, PERSONAL_PATH + "binding") == repr("<Control><Alt>p")

    print("PASS: Trixie search ranks Terminal before Lodge; shortcut and sort defaults preserve user choices")


if __name__ == "__main__":
    main()
