#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Check the shared factory banner and its expansion by the host's agetty.

An installed-image update is needed to test bootc's preservation of local edits.
"""

import os
import platform
import pty
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
FRAGMENT = "shared/outformat/image"
include = f"Include=%D/{FRAGMENT}/mkosi.conf"

for product in ("snow", "snowfield", "floe", "sundog"):
    profile = (ROOT / f"mkosi.profiles/{product}/mkosi.conf").read_text()
    assert include in profile.splitlines(), f"{product}: missing shared image fragment"
installer = (ROOT / "mkosi.profiles/firn-installer/mkosi.conf").read_text()
assert include not in installer.splitlines(), "The installer must keep its own banner"

config = (ROOT / FRAGMENT / "mkosi.conf").read_text().splitlines()
assert f"ExtraTrees=%D/{FRAGMENT}/tree" in config, "The banner must land after dpkg"
issue = ROOT / FRAGMENT / "tree/etc/issue"
assert issue.read_bytes() == b"\\S{NAME} \\n \\l\n", "Use NAME and keep the hostname and tty escapes"

# --show-issue reads terminal attributes even though it doesn't start login.
master, slave = pty.openpty()
try:
    rendered = subprocess.run(
        ["agetty", "--show-issue", "--issue-file", str(issue)],
        stdin=slave,
        capture_output=True,
        text=True,
        check=True,
        timeout=10,
    ).stdout
finally:
    os.close(slave)
    os.close(master)

name = platform.freedesktop_os_release()["NAME"]
assert rendered.lstrip("\n").startswith(name + " "), repr(rendered)
print("PASS: the shared bootc banner displays the os-release NAME")
