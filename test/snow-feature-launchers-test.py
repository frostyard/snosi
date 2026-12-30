#!/usr/bin/python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Launcher ownership/wiring; --mounts also runs real CLI and service merges.

Requires systemd 257+, util-linux and overlayfs for --mounts. Keep the real
mount test explicit: some CI runners do not allow unprivileged user namespaces.
"""
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import time


REPO = Path(__file__).resolve().parents[1]
SNOW = REPO / "shared/snow"
TREE = SNOW / "tree"
WATCHER = TREE / "usr/libexec/snow-feature-launchers"
UNIT = TREE / "usr/lib/systemd/system/snow-feature-launchers.service"
TMPFILES = TREE / "usr/lib/tmpfiles.d/snow-feature-launchers.conf"
GENERATOR = TREE / "usr/lib/systemd/user-environment-generators/70-snow-feature-launchers"
MODULE = runpy.run_path(str(WATCHER))
DATA = MODULE["DATA_DIR"]


def put(root, path, text=""):
    file = root / path
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(text)
    return file


def prepare(root):
    put(root, "usr/share/applications/vendor/base.desktop")
    copy = root / "usr/libexec/snow-feature-launchers"
    copy.parent.mkdir()
    shutil.copyfile(WATCHER, copy)
    subprocess.run([SNOW / "finalize/feature-launchers.finalize"], check=True,
                   env={**os.environ, "BUILDROOT": str(root)})


def wait_for(label, predicate):
    deadline = time.monotonic() + 5
    while not predicate():
        assert time.monotonic() < deadline, label
        time.sleep(0.04)


def finish(process):
    process.terminate()
    process.wait(timeout=5)


def fixture(root):
    prepare(root)
    put(root, "usr/.systemd-sysext/extensions", "feature\n")
    original = put(root, "usr/share/applications/namespace/feature.desktop")
    collision = put(root, "usr/share/applications/collision.desktop")
    same = put(root, "usr/share/applications/same.desktop")
    apps = root / DATA / "applications"
    apps.mkdir(parents=True)
    (apps.parent / ".owned").mkdir()
    admin = put(apps, "collision.desktop", "admin launcher")
    (apps / "same.desktop").symlink_to(same)
    same_inode = (apps / "same.desktop").lstat().st_ino
    flatpak = put(root, "var/lib/flatpak/exports/share/applications/feature.desktop", "Flatpak launcher")
    alias = apps / "namespace-feature.desktop"

    # Startup discovers an already merged launcher, not base or conflicting IDs.
    watcher = subprocess.Popen([WATCHER, "--root", root])
    try:
        wait_for("startup must publish merged app", alias.is_symlink)
        assert alias.readlink() == original
        assert not (apps / "vendor-base.desktop").exists()
        assert admin.read_text() == "admin launcher" and collision.is_file()
        assert (apps / "same.desktop").lstat().st_ino == same_inode
    finally:
        finish(watcher)

    # Model an admin replacing a link with a different inode, even with
    # exactly the same destination as the link we created.
    replaced = put(root, "usr/share/applications/replaced.desktop")
    base = {"vendor-base.desktop"}
    MODULE["reconcile"](root, base)
    (apps / "replaced.desktop").unlink()
    (apps / "replaced.desktop").symlink_to(replaced)
    replaced_inode = (apps / "replaced.desktop").lstat().st_ino

    # The preference can change without a mount change (deferred disable),
    # or not change at all (refused disable). Even a fresh scan keeps the app.
    alias_inode = alias.lstat().st_ino
    for pref in ("true", "false"):
        put(root, "etc/sysupdate.d/feature.feature.d/00-updex.conf", f"[Feature]\nEnabled={pref}\n")
        MODULE["reconcile"](root, base)
        assert alias.lstat().st_ino == alias_inode

    # Simulate dirty runtime state on a watcher restart without an active
    # mount. Old image entries on disk and preferences are not proof of merge.
    (root / "usr/.systemd-sysext/extensions").unlink()
    watcher = subprocess.Popen([WATCHER, "--root", root])
    try:
        wait_for("startup must clear obsolete aliases", lambda: not alias.is_symlink())
        assert admin.read_text() == "admin launcher"
        assert (apps / "same.desktop").lstat().st_ino == same_inode
        assert (apps / "replaced.desktop").lstat().st_ino == replaced_inode
        assert flatpak.read_text() == "Flatpak launcher"
    finally:
        finish(watcher)


def wiring():
    link = UNIT.parent / "multi-user.target.wants" / UNIT.name
    assert link.is_symlink() and link.resolve() == UNIT
    unit = UNIT.read_text()
    assert "Type=simple\n" in unit and "ExecStart=/usr/libexec/snow-feature-launchers\n" in unit
    assert "Restart=on-failure\n" in unit
    assert "After=systemd-sysext.service systemd-tmpfiles-setup.service\n" in unit
    assert not any(line.startswith(("Before=", "Requires=", "PrivateMounts=", "ProtectSystem="))
                   for line in unit.splitlines())
    assert TMPFILES.read_text().splitlines()[-3:] == [
        f"d /{DATA} 0755 root root -", f"d /{DATA}/applications 0755 root root -",
        f"d /{DATA}/.owned 0700 root root -",
    ]
    for existing in ("", "/var/lib/flatpak/exports/share:/usr/local/share:/usr/share"):
        result = subprocess.check_output([GENERATOR], text=True, env={"XDG_DATA_DIRS": existing})
        assert result == f"XDG_DATA_DIRS={existing or '/usr/local/share:/usr/share'}:/{DATA}\n"
    assert subprocess.check_output([GENERATOR], env={"XDG_DATA_DIRS": f"/usr/share:/{DATA}"}) == b""


def live_mounts(root):
    # A shared fixture mount receives the child's mounts; /run is private to
    # this test so neither sysext's workspace nor its socket touches the host.
    subprocess.run(["mount", "-t", "tmpfs", "tmpfs", "/run"], check=True)
    prepare(root)
    subprocess.run(["mount", "--bind", root, root], check=True)
    subprocess.run(["mount", "--make-shared", root], check=True)
    try:
        live_transitions(root)
    finally:
        subprocess.run(["umount", "--recursive", root], check=True)


def live_transitions(root):
    put(root, "usr/lib/os-release", "ID=snow\nVERSION_ID=13\n")
    ext = root / "etc/extensions/feature"
    release = put(ext, "usr/lib/extension-release.d/extension-release.feature", "ID=snow\nVERSION_ID=13\n")
    put(ext, "usr/share/applications/feature.desktop", "[Desktop Entry]\nType=Application\nName=FrostyardMountProbe\nExec=/bin/true\n")
    # Test the shipped tmpfiles rules, not a test-only way to make the directories.
    shutil.copyfile(TMPFILES, put(root, "usr/lib/tmpfiles.d/snow-feature-launchers.conf"))
    subprocess.run(["systemd-tmpfiles", "--root=" + str(root), "--create", TMPFILES.name], check=True)
    alias = root / DATA / "applications/feature.desktop"
    actual = root / "usr/share/applications/feature.desktop"
    path = shutil.which("systemd-sysext")
    sysext = [path, "--root=" + str(root), "--no-reload"]
    env = {**os.environ, "SYSTEMD_SYSEXT_HIERARCHIES": "/usr"}
    socket = "/run/sysext-test.sock"

    def cli(action):
        subprocess.run([*sysext, action], env=env, check=True, timeout=8)

    # Start the watcher against an already merged extension. Its subsequent
    # remove and republish must be caused by mount notifications, not startup.
    cli("refresh")
    watcher = subprocess.Popen([WATCHER, "--root", root])
    service = subprocess.Popen(["systemd-socket-activate", "--accept", "--fdname=varlink",
                                "--listen=" + socket, "--", *sysext], env=env)
    try:
        wait_for("socket activation service ready", Path(socket).exists)
        wait_for("startup must publish the already merged app", alias.is_symlink)
        cli("unmerge")
        wait_for("CLI unmerge must wake the watcher", lambda: not alias.is_symlink())
        cli("refresh")
        cli("refresh")  # Updex may refresh twice; this is still the same ID.
        wait_for("CLI refresh must wake the watcher", alias.is_symlink)
        assert alias.readlink() == actual
        cli("unmerge")
        wait_for("CLI unmerge must wake the watcher", lambda: not alias.is_symlink())
        # Exercise the real socket-activated sysext service as well. The updex
        # suite-switch service launches the CLI above in the host namespace.
        subprocess.run(["varlinkctl", "--timeout=5s", "call", socket, "io.systemd.sysext.Refresh",
                        '{"noReload":true}'], check=True)
        wait_for("service refresh must wake the watcher", alias.is_symlink)
        assert alias.readlink() == actual
    finally:
        finish(service)
        finish(watcher)

    # Replay startup with a switched deployment that refuses the old image.
    # Keep the dirty aliases here to prove that startup reconciles them too.
    release.write_text("ID=snow\nVERSION_ID=14\n")
    cli("refresh")
    assert not actual.exists() and alias.is_symlink()
    watcher = subprocess.Popen([WATCHER, "--root", root])
    try:
        wait_for("startup on incompatible suite must lose its alias", lambda: not alias.is_symlink())
    finally:
        finish(watcher)

    # A read failure on startup must not make merging depend on this service.
    (root / MODULE["BASE_IDS"]).unlink()
    failed = subprocess.Popen([WATCHER, "--root", root])
    release.write_text("ID=snow\nVERSION_ID=13\n")
    cli("refresh")
    assert failed.wait(timeout=5) != 0
    assert actual.exists()


if sys.argv[1:] == ["--mounts"]:
    with tempfile.TemporaryDirectory(prefix="snow-launchers-", dir="/tmp") as temp:
        subprocess.run(["unshare", "--user", "--map-root-user", "--mount", "--propagation", "private",
                        "--pid", "--fork", "--kill-child", "--mount-proc",
                        sys.executable, __file__, "--isolated", temp], check=True)
    print("PASS: live sysext CLI and socket-service mounts")
elif len(sys.argv) == 3 and sys.argv[1] == "--isolated":
    assert os.geteuid() == 0 and os.getpid() == 1, "use --mounts to isolate the test"
    live_mounts(Path(sys.argv[2]))
elif len(sys.argv) == 1:
    wiring()
    with tempfile.TemporaryDirectory() as temp:
        fixture(Path(temp))
    print("PASS: launcher ownership, startup and wiring")
else:
    raise SystemExit("Usage: snow-feature-launchers-test.py [--mounts]")
