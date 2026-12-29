#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Resolve the suite/profile wiring and test vendor masks with real systemctl."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TRIXIE = ROOT / "shared/suite/trixie"
SCRIPT = TRIXIE / "gnome-keyring-mask.postinst"
TREE = TRIXIE / "snow-tree"
PRESET = Path("usr/lib/systemd/user-preset/90-snow-keyring.preset")
DAEMON = "gnome-keyring-daemon"


def check_scope():
    for release in ("trixie", "forky"):
        for profile in ("snow", "snowfield", "floe", "sundog", "firn-installer", None):
            args = [
                os.environ.get("MKOSI", "mkosi"), "--force", "--image-version", "0",
                "--release", release,
            ]
            if profile:
                args.extend(("--profile", profile))
            summary = json.loads(subprocess.check_output([*args, "--json", "summary"], cwd=ROOT))
            for image in summary["Images"]:
                wanted = release == "trixie" and profile in ("snow", "snowfield") and image["Image"] == "main"
                label = f"{release} {profile or 'default'}:{image['Image']}"
                scripts = image.get("PostInstallationScripts") or []
                trees = [entry["Source"] for entry in image.get("ExtraTrees") or []]
                assert scripts.count(str(SCRIPT)) == int(wanted), f"{label}: wrong keyring mask hook"
                assert trees.count(str(TREE)) == int(wanted), f"{label}: wrong trixie Snow tree"


def check_presets(root):
    units = root / "usr/lib/systemd/user"
    units.mkdir(parents=True)
    global_units = root / "etc/systemd/user"
    global_units.mkdir(parents=True)
    (root / "etc/os-release").touch()  # --root expects an OS tree.
    (root / "dev").mkdir()
    (root / "dev/null").touch()  # Model the mask target in the offline root.
    targets = {
        f"{DAEMON}.socket": "sockets.target",
        f"{DAEMON}.service": "graphical-session-pre.target",
        "gcr-ssh-agent.socket": "sockets.target",
        "gcr-ssh-agent.service": "graphical-session-pre.target",
        "ssh-agent.socket": "sockets.target",
        "gpg-agent.socket": "sockets.target",
        "gpg-agent-ssh.socket": "sockets.target",
    }
    for name, target in targets.items():
        also = f"Also={DAEMON}.socket\n" if name == f"{DAEMON}.service" else ""
        (units / name).write_text(f"[Install]\nWantedBy={target}\n{also}")

    def ctl(*args, check=True):
        return subprocess.run(
            ["systemctl", "--root", str(root), "--global", *args],
            check=check, capture_output=True, text=True,
        )

    def link(name):
        return global_units / f"{targets[name]}.wants" / name

    ctl("preset-all")  # Old image: default enable, including the daemon's Also= socket.
    for name in targets:
        assert link(name).is_symlink(), f"fixture did not enable {name}"

    subprocess.run([str(SCRIPT)], env={**os.environ, "BUILDROOT": str(root)}, check=True)
    (root / PRESET).parent.mkdir()
    shutil.copyfile(TREE / PRESET, root / PRESET)
    masked = (f"{DAEMON}.socket", f"{DAEMON}.service")
    for name in masked:
        # Existing /etc wants links still point at the vendor paths, but
        # systemd sees those paths as masks even with links carried on upgrade.
        assert link(name).is_symlink() and (units / name).readlink() == Path("/dev/null")
        state = ctl("is-enabled", name, check=False)
        assert state.stdout.strip() == "masked", state
        enable = ctl("enable", name, check=False)
        assert enable.returncode and "masked" in enable.stderr, enable

    # Model fresh-image /etc for the next preset run.
    for name in targets:
        link(name).unlink()

    # Build / first boot / migration apply preset-all; reconciliation is
    # enable-only and skips masked units. Neither should recreate the links.
    ctl("preset-all")
    ctl("--preset-mode=enable-only", "preset", *masked)
    for name in targets:
        assert link(name).is_symlink() == (not name.startswith(DAEMON)), name


if __name__ == "__main__":
    check_scope()
    print("ok - keyring workaround is scoped to trixie Snow and Snowfield")
    with tempfile.TemporaryDirectory(prefix="snow-keyring-mask-") as temp:
        check_presets(Path(temp))
    print("ok - vendor masks defeat old links and presets leave SSH/GPG agent units enabled")
