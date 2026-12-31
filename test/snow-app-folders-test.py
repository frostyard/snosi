#!/usr/bin/python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Compile Snow's app-folder schema and dconf inputs and read their result."""

import ast
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


REPO = Path(__file__).resolve().parents[1]
SYSTEM_SCHEMAS = Path("/usr/share/glib-2.0/schemas")
SCHEMA_NAMES = (
    "org.gnome.desktop.app-folders.gschema.xml",
    "org.gnome.desktop.background.gschema.xml",
    "org.gnome.desktop.interface.gschema.xml",
    "org.gnome.desktop.search-providers.gschema.xml",
    "org.gnome.desktop.wm.preferences.gschema.xml",
    "org.gnome.shell.gschema.xml",
)
OVERRIDE = REPO / "shared/snow/tree/usr/share/glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override"
KEYFILES = REPO / "shared/snow/tree/etc/dconf/db/distro.d"
SEARCH_PROVIDERS = "org.gnome.desktop.search-providers"
SEARCH_PROVIDER_IDS = [
    "io.github.kolunmi.Bazaar.desktop",
    "org.gnome.Calculator.desktop",
]

EXPECTED = {
    "Office": [
        "org.libreoffice.LibreOffice.writer.desktop",
        "org.libreoffice.LibreOffice.calc.desktop",
        "org.libreoffice.LibreOffice.impress.desktop",
        "org.gnome.Evince.desktop",
        "org.gnome.SimpleScan.desktop",
        "com.github.flxzt.rnote.desktop",
        "md.obsidian.Obsidian.desktop",
        "org.onlyoffice.desktopeditors.desktop",
        "org.libreoffice.LibreOffice.draw.desktop",
        "org.libreoffice.LibreOffice.desktop",
        "org.libreoffice.LibreOffice.base.desktop",
        "org.libreoffice.LibreOffice.math.desktop",
    ],
    "PhotosMusicVideo": [
        "org.gnome.Loupe.desktop",
        "org.gnome.Snapshot.desktop",
        "org.gnome.Decibels.desktop",
        "org.gnome.Showtime.desktop",
        "org.gnome.SoundRecorder.desktop",
        "de.haeckerfelix.Shortwave.desktop",
    ],
    "Utilities": [
        "org.gnome.clocks.desktop",
        "org.gnome.Characters.desktop",
        "org.gnome.font-viewer.desktop",
        "org.gnome.Maps.desktop",
        "org.gnome.Weather.desktop",
        "org.gnome.FileRoller.desktop",
        "org.gnome.Connections.desktop",
        "fr.romainvigier.MetadataCleaner.desktop",
    ],
    "System": [
        "org.gnome.DiskUtility.desktop",
        "org.gnome.SystemMonitor.desktop",
        "org.gnome.baobab.desktop",
        "org.gnome.Logs.desktop",
        "org.gnome.DejaDup.desktop",
        "com.mattjakeman.ExtensionManager.desktop",
        "io.github.flattool.Warehouse.desktop",
        "page.tesk.Refine.desktop",
        "com.github.tchx84.Flatseal.desktop",
        "bbrew.desktop",
        "org.freedesktop.MalcontentControl.desktop",
    ],
    "Containers": [
        "com.ranfdev.DistroShelf.desktop",
        "org.gnome.Boxes.desktop",
        "remote-viewer.desktop",
        "io.github.dvlv.boxbuddyrs.desktop",
        "io.podman_desktop.PodmanDesktop.desktop",
        "com.github.marhkb.Pods.desktop",
    ],
    "Developer": [
        "com.microsoft.VSCode.desktop",
        "com.visualstudio.code.desktop",
        "chatgpt.desktop",
        "com.anthropic.Claude.desktop",
        "GitDesktop.desktop",
        "GitHub Copilot.desktop",
        "openbot.desktop",
        "Paseo.desktop",
        "t3code.desktop",
    ],
    "Microsoft365": [
        "o365-excel.desktop",
        "o365-onedrive.desktop",
        "o365-onenote.desktop",
        "o365-outlook.desktop",
        "o365-powerpoint.desktop",
        "o365-sharepoint.desktop",
        "o365-teams.desktop",
        "o365-word.desktop",
        "intuneme-edge.desktop",
        "intuneme-portal.desktop",
    ],
}

NAMES = {
    "Office": "Office",
    "PhotosMusicVideo": "Media",
    "Utilities": "Utilities",
    "System": "System",
    "Containers": "Containers",
    "Developer": "Developer",
    "Microsoft365": "Microsoft 365",
}


def run(command, env):
    return subprocess.check_output(command, env=env, text=True).strip()


def compile_profile(root, name, sources):
    databases = root / "db"
    databases.mkdir(exist_ok=True)
    database = databases / name
    subprocess.run(["dconf", "compile", str(database), str(sources)], check=True)
    profile = root / f"profile-{name}"
    profile.write_text(f"file-db:{database}\nfile-db:{databases / 'distro'}\n")
    return profile


def read_setting(env, schema, key, path=None):
    if path is not None:
        schema = f"{schema}:{path}"
    return run(["gsettings", "get", schema, key], env)


def read_array(env, schema, key, path=None):
    value = read_setting(env, schema, key, path)
    if value.startswith("@as "):
        value = value[4:]
    return ast.literal_eval(value)


def override_section_keys(text, section):
    """Return keys in one gschema override section, ignoring comments."""
    keys = []
    in_section = False
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("["):
            in_section = stripped == f"[{section}]"
        elif in_section and stripped and not stripped.startswith("#"):
            keys.append(stripped.split("=", 1)[0].strip())
    return keys


def format_strv(values):
    return "@as []" if not values else repr(values)


def main():
    for tool in ("dconf", "glib-compile-schemas", "gsettings"):
        if shutil.which(tool) is None:
            raise SystemExit(
                f"{tool} is required (install dconf-cli, gnome-shell-common, "
                "gsettings-desktop-schemas and libglib2.0-bin)"
            )
    for name in SCHEMA_NAMES:
        if not (SYSTEM_SCHEMAS / name).is_file():
            raise SystemExit(f"missing schema: {SYSTEM_SCHEMAS / name}")

    override = OVERRIDE.read_text()
    assert "[org.gnome.desktop.app-folders]" not in override
    assert "[org/gnome/desktop/app-folders/" not in override
    assert override_section_keys(override, SEARCH_PROVIDERS) == ["enabled"]
    for other_override in OVERRIDE.parent.glob("*.override"):
        if other_override != OVERRIDE:
            assert not override_section_keys(other_override.read_text(), SEARCH_PROVIDERS)

    with tempfile.TemporaryDirectory(prefix="snow-app-folders-") as temp:
        root = Path(temp)
        schemas = root / "schemas"
        schemas.mkdir()
        for name in SCHEMA_NAMES:
            shutil.copyfile(SYSTEM_SCHEMAS / name, schemas / name)
        for enums in SYSTEM_SCHEMAS.glob("*.enums.xml"):
            shutil.copyfile(enums, schemas / enums.name)
        shutil.copyfile(OVERRIDE, schemas / OVERRIDE.name)
        subprocess.run(["glib-compile-schemas", "--strict", str(schemas)], check=True)

        distro = root / "db"
        distro.mkdir()
        subprocess.run(["dconf", "compile", str(distro / "distro"), str(KEYFILES)], check=True)
        profile = root / "profile-distro"
        profile.write_text(f"file-db:{distro / 'distro'}\n")

        env = {
            **os.environ,
            "DCONF_PROFILE": str(profile),
            "GSETTINGS_BACKEND": "dconf",
            "GSETTINGS_SCHEMA_DIR": str(schemas),
            "XDG_CONFIG_HOME": str(root / "config"),
        }

        # No provider desktop file or INI is needed to compile or read these
        # defaults. Only the two intended default-disabled providers are opted in.
        assert read_array(env, SEARCH_PROVIDERS, "enabled") == SEARCH_PROVIDER_IDS

        schema = "org.gnome.desktop.app-folders"
        children = read_array(env, schema, "folder-children")
        assert children == list(EXPECTED), children
        defined = []
        for keyfile in sorted(KEYFILES.iterdir()):
            defined.extend(re.findall(
                r"^\[org/gnome/desktop/app-folders/folders/([^]]+)]$",
                keyfile.read_text(),
                re.MULTILINE,
            ))
        assert defined == children, (defined, children)

        all_apps = []
        for folder in children:
            path = f"/org/gnome/desktop/app-folders/folders/{folder}/"
            folder_schema = f"{schema}.folder"
            apps = read_array(env, folder_schema, "apps", path)
            assert apps, f"{folder} has no apps"
            assert apps == EXPECTED[folder], (folder, apps)
            assert all(app.endswith(".desktop") for app in apps), folder
            assert read_setting(env, folder_schema, "name", path) == repr(NAMES[folder])
            assert read_setting(env, folder_schema, "translate", path) == "false"
            all_apps.extend(apps)

            categories = read_array(env, folder_schema, "categories", path)
            expected_categories = ["Distrobox"] if folder == "Containers" else []
            assert categories == expected_categories, (folder, categories)

        assert len(all_apps) == len(set(all_apps)), "an app is in more than one folder"
        assert "org.frostyard.ChairLift.desktop" not in all_apps
        assert "org.gnome.Ptyxis.desktop" not in all_apps

        # A compiled user database has priority over Snow's compiled defaults.
        custom_sources = root / "custom-keyfiles"
        custom_sources.mkdir()
        (custom_sources / "01-personal").write_text(
            "[org/gnome/desktop/app-folders]\n"
            "folder-children=['Personal']\n\n"
            "[org/gnome/desktop/app-folders/folders/Personal]\n"
            "apps=['org.example.Personal.desktop']\n"
            "name='Personal'\n"
            "translate=false\n"
        )
        custom_profile = compile_profile(root, "custom", custom_sources)
        custom_env = {**env, "DCONF_PROFILE": str(custom_profile)}
        assert read_array(custom_env, schema, "folder-children") == ["Personal"]

        # An explicit account list, including an empty one, has priority over
        # Snow's vendor default. Another account can opt in only Bazaar.
        for name, enabled, disabled in (
            ("search-off", [], []),
            ("search-on", ["io.github.kolunmi.Bazaar.desktop"], ["org.gnome.Settings.desktop"]),
        ):
            choices = root / f"{name}-keyfiles"
            choices.mkdir()
            (choices / "01-personal").write_text(
                "[org/gnome/desktop/search-providers]\n"
                f"enabled={format_strv(enabled)}\n"
                f"disabled={format_strv(disabled)}\n"
            )
            profile = compile_profile(root, name, choices)
            choice_env = {**env, "DCONF_PROFILE": str(profile)}
            assert read_array(choice_env, SEARCH_PROVIDERS, "enabled") == enabled
            assert read_array(choice_env, SEARCH_PROVIDERS, "disabled") == disabled

    print("PASS: compiled Snow folders and search defaults preserve user choices")


if __name__ == "__main__":
    main()
