#!/usr/bin/python3
"""Check that Snow hides Debian chooser entries and disables unwanted launchers."""

from configparser import ConfigParser
from pathlib import Path
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
COMPOSITION = ROOT / "shared/composition/snow/mkosi.conf"
FINALIZE = ROOT / "shared/snow/finalize/debian-leftovers.finalize"
SNOW_XML = ROOT / "shared/snow/tree/usr/share/gnome-background-properties/snow.xml"
OVERRIDE = ROOT / "shared/snow/tree/usr/share/glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override"


def put(root: Path, relative: str, text: str) -> Path:
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    return path


def main() -> None:
    lines = COMPOSITION.read_text().splitlines()
    hook = "FinalizeScripts=%D/" + str(FINALIZE.relative_to(ROOT))
    assert hook in lines, "Snow/Snowfield composition must run the Debian leftovers finalize"
    assert FINALIZE.is_file() and os.access(FINALIZE, os.X_OK), "finalize hook must exist and be executable"

    composition = COMPOSITION.read_text()
    assert "PostInstallationScripts=%D/shared/snow/scripts/postinstall/snow.postinst.chroot" in composition

    # Mozc's Debian conffile is replaced after package installation, not via skel.
    assert "ExtraTrees=%D/shared/snow/tree" in lines
    mask = ROOT / "shared/snow/tree/etc/xdg/autostart/ibus-mozc-gnome-initial-setup.desktop"
    entry = ConfigParser(interpolation=None)
    with mask.open() as f:
        entry.read_file(f)
    assert entry["Desktop Entry"]["Type"] == "Application"
    assert entry["Desktop Entry"]["Hidden"] == "true"
    assert "Exec" not in entry["Desktop Entry"]

    # Both suites include the same neutral Snow composition.
    assert (ROOT / "mkosi.profiles/snow/mkosi.conf").read_text().find("shared/composition/snow/mkosi.conf") >= 0
    assert (ROOT / "mkosi.profiles/snowfield/mkosi.conf").read_text().find("shared/composition/snow/mkosi.conf") >= 0

    xml = SNOW_XML.read_text()
    assert "<name>Snow</name>" in xml
    assert "/usr/share/backgrounds/snow/snow-l.svg" in xml
    assert "/usr/share/backgrounds/snow/snow-d.svg" in xml

    gschema = OVERRIDE.read_text()
    assert "picture-uri='file:///usr/share/backgrounds/snow/snow-l.svg'" in gschema
    assert "picture-uri-dark='file:///usr/share/backgrounds/snow/snow-d.svg'" in gschema

    with tempfile.TemporaryDirectory(prefix="snow-debian-leftovers-") as temp:
        root = Path(temp)
        put(root, "usr/share/gnome-background-properties/debian-softwaves.xml", "<wallpapers></wallpapers>")
        put(root, "usr/share/gnome-background-properties/debian-lines.xml", "<wallpapers></wallpapers>")
        put(root, "usr/share/gnome-background-properties/snow.xml", xml)
        put(root, "usr/share/backgrounds/debian/softwaves.svg", '<svg><rect/></svg>')
        put(root, "usr/share/backgrounds/debian/lines.svg", '<svg><rect/></svg>')

        vim = put(root, "usr/share/applications/vim.desktop",
                  "[Desktop Entry]\nName=Vim\nExec=vim %F\nTerminal=true\nType=Application\n")
        legacy_vim = put(root, "usr/share/gnome/applications/vim.desktop",
                         "[Desktop Entry]\nName=Vim\nExec=vim %F\nTerminal=true\nType=Application\n")
        im_config = put(root, "usr/share/applications/im-config.desktop",
                         "[Desktop Entry]\nName=Input Method\nExec=im-config\nTerminal=false\nType=Application\n")

        # An existing account's Debian picture choice is deployment/user state, not a package file.
        put(root, "usr/share/glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override",
            "[org.gnome.desktop.background]\npicture-uri='file:///usr/share/backgrounds/debian/softwaves.svg'\n")

        result = subprocess.run([FINALIZE], env=dict(os.environ, BUILDROOT=str(root)),
                                capture_output=True, text=True)
        assert result.returncode == 0, result.stderr

        assert not list((root / "usr/share/gnome-background-properties").glob("debian-*.xml"))
        assert (root / "usr/share/gnome-background-properties/snow.xml").read_text() == xml
        assert (root / "usr/share/backgrounds/debian/softwaves.svg").is_file()
        assert (root / "usr/share/backgrounds/debian/lines.svg").is_file()

        for desktop in (vim, legacy_vim, im_config):
            text = desktop.read_text()
            assert "[Desktop Entry]\n" in text
            assert "\nNoDisplay=true\n" in text

        assert "Exec=vim %F\n" in vim.read_text()
        assert "Terminal=true\n" in vim.read_text()
        assert "Exec=vim %F\n" in legacy_vim.read_text()
        assert "Exec=im-config\n" in im_config.read_text()

        account_setting = root / "usr/share/glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override"
        assert "picture-uri='file:///usr/share/backgrounds/debian/softwaves.svg'" in account_setting.read_text()

    print("ok - Debian chooser entries disappear, package launchers stay usable, and Snow/user data remains")


if __name__ == "__main__":
    main()
