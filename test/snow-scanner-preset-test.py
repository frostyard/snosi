#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Test the scanner default and explicit opt-in with real systemctl."""
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


REPO = Path(__file__).resolve().parents[1]
SYSTEM = Path("usr/lib/systemd/system")
PRESETS = Path("usr/lib/systemd/system-preset")
SOCKET = "saned.socket"
LINK = Path("etc/systemd/system/sockets.target.wants") / SOCKET


def ctl(root, *args, check=True):
    return subprocess.run(
        ["systemctl", f"--root={root}", *args], check=check,
        capture_output=True, text=True,
    ).stdout.strip()


def paths(conf, key):
    return [REPO / p for p in re.findall(rf"^{key}=%D/(.+)$", conf.read_text(), re.M)]


def compose(root, product, suite):
    profile = REPO / f"mkosi.profiles/{product}/mkosi.conf"
    composition, = (p for p in paths(profile, "Include") if p.parent.parent == REPO / "shared/composition")
    trees = [REPO / "mkosi.images/base/mkosi.extra", *paths(composition, "ExtraTrees")]
    for conf in paths(composition, "Include"):
        if conf.parent == REPO / "shared/suite" / suite:
            trees.extend(paths(conf, "ExtraTrees"))

    (root / PRESETS).mkdir(parents=True)
    (root / SYSTEM).mkdir()
    (root / "etc").mkdir()
    # Debian's fallback policy and sane-utils' Trixie/Forky install wiring.
    (root / PRESETS / "99-default.preset").write_text("enable *\n")
    (root / SYSTEM / SOCKET).write_text(
        "[Socket]\nListenStream=6566\nAccept=yes\nMaxConnections=64\n\n"
        "[Install]\nWantedBy=sockets.target\n"
    )
    (root / SYSTEM / "saned@.service").write_text("[Install]\nAlso=saned.socket\n")
    (root / SYSTEM / "saned.service").symlink_to("/dev/null")
    for tree in trees:
        for rel in (SYSTEM, PRESETS):
            if (tree / rel).is_dir():
                shutil.copytree(tree / rel, root / rel, symlinks=True, dirs_exist_ok=True)


with tempfile.TemporaryDirectory(prefix="snow-scanner-preset-") as tmp:
    for suite in ("trixie", "forky"):
        for product in ("snow", "snowfield", "floe", "sundog"):
            state = "disabled" if product in ("snow", "snowfield") else "enabled"
            name = f"{product}/{suite}"
            root = Path(tmp) / name
            compose(root, product, suite)
            ctl(root, "preset-all")
            assert ctl(root, "is-enabled", SOCKET, check=False) == state, name
            assert (root / LINK).is_symlink() == (state == "enabled"), name
            if state == "disabled":
                # Check the enablement half of enable --now; there's no PID 1 in this fixture.
                ctl(root, "enable", SOCKET)
                assert (root / LINK).is_symlink(), name
                # Reconciliation is enable-only, even if asked to preset this socket.
                ctl(root, "--preset-mode=enable-only", "preset", SOCKET)
                assert ctl(root, "is-enabled", SOCKET) == "enabled", name
            print(f"ok - {name}: fresh-install scanner preset ({state})")
