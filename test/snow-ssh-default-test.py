#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Exercise the Snow SSH preset and first-boot key choice without booting a VM."""
import os
import re
import shlex
import shutil
import subprocess
import tempfile
from pathlib import Path


REPO = Path(__file__).resolve().parents[1]
BASE = REPO / "mkosi.images/base/mkosi.extra"
SNOW = REPO / "shared/snow/tree"
SYSTEM = Path("usr/lib/systemd/system")
PRESETS = Path("usr/lib/systemd/system-preset")
SSH_UNITS = ("ssh.service", "ssh.socket")
HELPER = Path("usr/libexec/snow-ssh-first-boot")
FIRST_BOOT = SYSTEM / "snow-ssh-first-boot.service"
MIGRATION = SYSTEM / "preset-migration.service.d/10-legacy-ssh.conf"
GUARD = REPO / "shared/snow/finalize/ssh-default.finalize"


def ctl(root, *args, check=True):
    return subprocess.run(
        ["systemctl", f"--root={root}", *args], check=check,
        capture_output=True, text=True,
    )


def states(root):
    return ctl(root, "is-enabled", *SSH_UNITS, check=False).stdout.splitlines()


def compose(root, product):
    # Compose the trees declared by the product fragment in order, as mkosi
    # does. Package unit fixtures use the Debian Trixie/Forky [Install] sections.
    profile = (REPO / f"mkosi.profiles/{product}/mkosi.conf").read_text()
    composition = re.search(r"^Include=%D/(shared/composition/.*\.conf)$", profile, re.M)[1]
    conf = (REPO / composition).read_text()
    for rel in (SYSTEM, PRESETS, HELPER.parent):
        for tree in [BASE, *(REPO / p for p in re.findall(r"^ExtraTrees=%D/(.*)$", conf, re.M))]:
            if (tree / rel).is_dir():
                shutil.copytree(tree / rel, root / rel, symlinks=True, dirs_exist_ok=True)
    (root / "etc").mkdir()
    for name, section in (
        ("ssh.service", "WantedBy=multi-user.target\nAlias=sshd.service\n"),
        ("ssh.socket", "WantedBy=sockets.target\n"),
        ("sshd-keygen.service", "WantedBy=ssh.service sshd.service sshd@.service ssh.socket\n"),
    ):
        (root / SYSTEM / name).write_text(f"[Install]\n{section}")
    (root / PRESETS / "99-default.preset").write_text("enable *\n")
    return conf


def run_guard(root, expected=True):
    result = subprocess.run([GUARD], env={**os.environ, "BUILDROOT": str(root)}, capture_output=True, text=True)
    assert (result.returncode == 0) == expected, (result.stdout, result.stderr)


def simulate_key_choice(root):
    unit = (root / FIRST_BOOT).read_text()
    assert "\nConditionFirstBoot=yes\n" in unit and "\nRequiresMountsFor=/var\n" in unit
    assert "first-boot-complete.target" in re.search(r"^Before=(.+)$", unit, re.M)[1].split()
    assert f"\nExecStart=/{HELPER}\n" in unit
    assert (root / SYSTEM / "multi-user.target.wants" / FIRST_BOOT.name).resolve() == root / FIRST_BOOT

    # Relocate the two inputs and capture the systemctl call. Don't start a
    # daemon in the host or invent a production environment override.
    script = (root / HELPER).read_text().replace("/var/", f"{root}/var/").replace("/etc/", f"{root}/etc/")
    stub = root / "bin/systemctl"
    stub.parent.mkdir()
    stub.write_text('#!/bin/sh\nprintf "%s\\n" "$*"\n')
    stub.chmod(0o755)
    sync_stub = stub.with_name("sync")
    sync_stub.write_text('#!/bin/sh\nprintf "sync %s\\n" "$*"\n')
    sync_stub.chmod(0o755)

    def run():
        return subprocess.check_output(["bash", "-c", script], text=True,
                                       env={**os.environ, "PATH": f"{stub.parent}:{os.environ['PATH']}"})

    def write(path, content):
        path = root / path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)

    expected = f"--no-block enable --now ssh.service\nsync -f {root}/etc/systemd/system\n"
    assert run() == ""
    write("etc/tmpfiles.d/firn-home-desk.conf", "C /var/home/desk 0700 desk desk - /etc/skel\n")
    write("var/home/non-firn/.ssh/authorized_keys", "present\n")
    write("var/home/desk/.ssh/authorized_keys", "")
    assert run() == ""
    write("var/home/desk/.ssh/authorized_keys", "present\n")
    assert run() == expected
    (root / "var/home/desk/.ssh/authorized_keys").unlink()
    write("var/roothome/.ssh/authorized_keys", "present\n")
    assert run() == expected


def legacy(root):
    # Apply the migration drop-in's preset override to the scratch root.
    drop_in = (root / MIGRATION).read_text()
    for key in ("ExecStartPre", "ExecStopPost"):
        command = shlex.split(re.search(rf"^{key}=(.+)$", drop_in, re.M)[1])
        command = [command[0], *(str(root / arg[1:]) if arg.startswith("/run/") else arg for arg in command[1:])]
        subprocess.run(command, check=True)
        if key == "ExecStartPre":
            ctl(root, "preset-all")
            assert states(root) == ["enabled", "enabled"]
    # Reconciliation's enable-only preset can't remove existing links, and
    # the Snow default won't create them even if a legacy record misses SSH.
    ctl(root, "--preset-mode=enable-only", "preset", *SSH_UNITS)
    assert states(root) == ["enabled", "enabled"]
    ctl(root, "disable", *SSH_UNITS)
    ctl(root, "--preset-mode=enable-only", "preset", *SSH_UNITS)
    assert states(root) == ["disabled", "disabled"]


with tempfile.TemporaryDirectory(prefix="snow-ssh-default-") as temp:
    for product in ("snow", "snowfield", "floe", "sundog"):
        root = Path(temp) / product
        conf = compose(root, product)
        ctl(root, "preset-all")
        if product in ("floe", "sundog"):
            assert states(root) == ["enabled", "enabled"], product
            assert not (root / FIRST_BOOT).exists() and not (root / MIGRATION).exists()
            continue
        assert states(root) == ["disabled", "disabled"], product
        assert "FinalizeScripts=%D/shared/snow/finalize/ssh-default.finalize" in conf
        manifest = root / "usr/share/snosi/enablement-manifest.txt"
        manifest.parent.mkdir(parents=True)
        manifest.write_text("system ssh.service.wants/sshd-keygen.service\n")
        run_guard(root)
        manifest.write_text("system sockets.target.wants/ssh.socket\n")
        run_guard(root, expected=False)
        manifest.write_text("")
        vendor_wants = root / SYSTEM / "sockets.target.wants"
        vendor_wants.mkdir(exist_ok=True)
        vendor_link = vendor_wants / "ssh.socket"
        vendor_link.symlink_to("../ssh.socket")
        run_guard(root, expected=False)
        vendor_link.unlink()
        simulate_key_choice(root)
        legacy(root)
print("ok - Snow SSH default, product scope, installer key decision and legacy preset override")
