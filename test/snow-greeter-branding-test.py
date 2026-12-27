#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Check the factory and administrator GDM logos without a running greeter."""

import argparse
from configparser import ConfigParser
import os
from pathlib import Path
import shlex
import shutil
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
TREE = ROOT / "shared/snow/tree"
FINALIZE = ROOT / "shared/snow/finalize/greeter-logo.finalize"
COMPOSITION = ROOT / "shared/composition/snow/mkosi.conf"
KEYFILES = "usr/share/gdm/dconf"
DEFAULTS = "etc/gdm3/greeter.dconf-defaults"
DEBIAN_LINK = "90-debian-settings"
DATABASE = "/var/lib/gdm3/greeter-dconf-defaults"
GROUP = "org/gnome/login-screen"
LOGO = "/usr/share/snow/branding/login-logo.svg"
STOCK = "'/usr/share/images/vendor-logos/logo-text-version-64.png'"
SNOW = f"'{LOGO}'"
SVG = "{http://www.w3.org/2000/svg}"


def check_logo_art():
    svg = ElementTree.parse(TREE / LOGO.lstrip("/")).getroot()
    assert svg.tag == SVG + "svg"
    assert svg.get("viewBox") == "0 0 192 64"
    assert (svg.get("width"), svg.get("height")) == ("192", "64")
    assert svg.findtext(SVG + "title") == "Snow Linux"
    assert {element.tag for element in svg} == {SVG + "title", SVG + "path"}, (
        "The greeter wordmark must use paths, not live text or external images"
    )
    assert all(path.get("d", "").strip() for path in svg.findall(SVG + "path"))


def check_settings(buildroot, gdm_root, dconf):
    keyfiles = buildroot / KEYFILES
    defaults = buildroot / DEFAULTS
    defaults.parent.mkdir(parents=True)
    if gdm_root:
        # Recreate the deb's postinst (ucf) copy and keep the real upstream
        # settings, admin symlink and locks. Check the systemd startup path.
        service = (gdm_root / "usr/lib/systemd/system/gdm3.service").read_text()
        assert "ExecStartPre=/usr/share/gdm/generate-config" in service.splitlines()
        script = (gdm_root / "usr/share/gdm/generate-config").read_text()
        compile_cmd, = [shlex.split(line)[1:] for line in script.splitlines()
                        if line.startswith("as_gdm dconf compile ")]
        assert compile_cmd == ["dconf", "compile", DATABASE, "/" + KEYFILES]
        shutil.copytree(gdm_root / KEYFILES, keyfiles, symlinks=True)
        shutil.copyfile(gdm_root / "usr/share/gdm/greeter.dconf-defaults", defaults)
        profile = (gdm_root / "usr/share/dconf/profile/gdm").read_text()
        assert f"file-db:{DATABASE}" in profile.splitlines()
        db = buildroot / "greeter-db"
        profile_path = buildroot / "gdm.profile"
        profile_path.write_text(profile.replace(DATABASE, str(db)))
        env = dict(os.environ, DCONF_PROFILE=str(profile_path),
                   XDG_CONFIG_HOME=str(buildroot / "config"))
    else:
        # Minimal Debian-shaped fixture for make verify (no dconf needed).
        keyfiles.mkdir(parents=True)
        (keyfiles / "00-upstream-settings").write_text(
            f"[{GROUP}]\nlogo=''\n[org/gnome/desktop/interface]\nclock-show-date=true\n"
        )
        (keyfiles / DEBIAN_LINK).symlink_to("/" + DEFAULTS)
        defaults.write_text(f"[{GROUP}]\nlogo={STOCK}\nenable-smartcard-authentication=false\n")

    link = keyfiles / DEBIAN_LINK
    assert link.readlink() == Path("/" + DEFAULTS)
    link.unlink()
    link.symlink_to(defaults)  # Resolve the absolute link within the scratch root.

    def merged_settings():
        config = ConfigParser(interpolation=None)
        if gdm_root:
            subprocess.run([dconf, "compile", db, keyfiles], check=True, env=env)
            dump = subprocess.check_output([dconf, "dump", "/"], text=True, env=env)
            config.read_string(dump)
        else:
            config.read(sorted(path for path in keyfiles.iterdir() if path.is_file()))
        return {section: dict(config[section]) for section in config.sections()}

    expected = merged_settings()
    assert expected[GROUP]["logo"] == STOCK
    original = defaults.read_text()

    shutil.copytree(TREE, buildroot, dirs_exist_ok=True, symlinks=True)
    subprocess.run([FINALIZE], check=True, env=dict(os.environ, BUILDROOT=str(buildroot)))
    assert defaults.read_text() == original.replace(f"\nlogo={STOCK}\n", f"\nlogo={SNOW}\n")
    expected[GROUP]["logo"] = SNOW
    assert merged_settings() == expected, "Only the factory greeter logo may change"

    # The active /etc file may come from a previous deployment or the current
    # one. An administrator can even explicitly select Debian's old logo.
    for logo in ("'/etc/gdm3/organization.svg'", "''", STOCK):
        defaults.write_text(original.replace(f"\nlogo={STOCK}\n", f"\nlogo={logo}\n"))
        expected[GROUP]["logo"] = logo
        assert merged_settings() == expected, f"Administrator logo {logo} must win"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gdm-root", action="append", type=Path, default=[],
                        help="extracted Debian gdm3 package; compile instead of using the fixture")
    parser.add_argument("--dconf", default="dconf", help="dconf executable for --gdm-root")
    args = parser.parse_args()
    check_logo_art()
    assert "FinalizeScripts=%D/" + str(FINALIZE.relative_to(ROOT)) in (
        COMPOSITION.read_text().splitlines()
    )
    for gdm_root in args.gdm_root or [None]:
        with TemporaryDirectory(prefix="snow-greeter-") as tmp:
            check_settings(Path(tmp), gdm_root, args.dconf)
        print(f"ok - only the factory logo changes; administrator settings win ({gdm_root or 'fixture'})")


if __name__ == "__main__":
    main()
