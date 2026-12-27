#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Check the Snow GDM override and its image, without a running greeter."""

from configparser import ConfigParser
from pathlib import Path
from xml.etree import ElementTree

TREE = Path(__file__).resolve().parents[1] / "shared/snow/tree"
DROP_IN = TREE / "usr/share/gdm/dconf/99-snow-branding"
LOGO = "/usr/share/snow/branding/login-logo.svg"

config = ConfigParser()
assert config.read(DROP_IN, encoding="utf-8"), f"Missing GDM drop-in: {DROP_IN}"
assert config.sections() == ["org/gnome/login-screen"]
assert dict(config["org/gnome/login-screen"]) == {"logo": f"'{LOGO}'"}, (
    "Snow must override the greeter logo without changing login behavior"
)

svg = ElementTree.parse(TREE / LOGO.lstrip("/")).getroot()
assert svg.findtext("{http://www.w3.org/2000/svg}text") == "Snow Linux", (
    "The configured greeter image must display Snow Linux"
)
print("ok - the Snow GDM drop-in selects the shipped Snow Linux wordmark only")
