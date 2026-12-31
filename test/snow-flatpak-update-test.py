#!/usr/bin/python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Exercise the shipped updater with a real, local Flatpak remote and GI."""
import hashlib
import http.server
import importlib.machinery
import importlib.util
import os
import subprocess
import sys
import tempfile
import unittest
from functools import partial
from pathlib import Path
from threading import Thread
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
SNOW = ROOT / "shared/snow/tree/usr/lib"
WORKER = SNOW.parent / "libexec/snow-flatpak-update"
METER = ROOT / "mkosi.images/base/mkosi.extra/usr/libexec/snosi-network-is-metered"
loader = importlib.machinery.SourceFileLoader("snow_flatpak_update", str(WORKER))
spec = importlib.util.spec_from_loader(loader.name, loader)
worker = importlib.util.module_from_spec(spec)
sys.dont_write_bytecode = True
loader.exec_module(worker)


def flatpak(*args):
    return subprocess.check_output(["flatpak", *args], text=True).strip()


class UpdateTest(unittest.TestCase):
    def test_graphical_session_vendor_enablement(self):
        units = SNOW / "systemd/user"
        name = "snow-flatpak-update.timer"
        self.assertEqual(os.readlink(units / "graphical-session.target.wants" / name), "../" + name)
        timer = (units / name).read_text()
        self.assertIn("PartOf=graphical-session.target\n", timer)
        self.assertIn("OnActiveSec=15min\n", timer)
        self.assertIn("OnUnitInactiveSec=6h\n", timer)
        service = (units / "snow-flatpak-update.service").read_text()
        self.assertIn("ExecStart=/usr/libexec/snow-flatpak-update\n", service)
        for unit in (timer, service):
            self.assertNotIn("ConditionUser=", unit)
        products = {p.parent.name for p in (ROOT / "mkosi.profiles").glob("*/mkosi.conf")
                    if "Include=%D/shared/composition/snow/mkosi.conf" in p.read_text()}
        self.assertEqual(products, {"snow", "snowfield"})

    def test_logind_display_session(self):
        # The same high UID is eligible as a desktop user and ineligible
        # as a dynamic GDM greeter. A missing or unreadable class stays off.
        uid = 60615
        session = f"User={uid}\nType=wayland\n"
        for responses, allowed in [
            (["c17\n", session + "Class=user\n"], True),
            (["c17\n", session + "Class=greeter\n"], False),
            (["c17\n", session], False),
            (["c17\n", "User=1000\nType=wayland\nClass=user\n"], False),
            (["c17\n", f"User={uid}\nType=tty\nClass=user\n"], False),
            (["\n"], False),
            ([subprocess.CalledProcessError(1, "loginctl")], False),
            (["c17\n", subprocess.TimeoutExpired("loginctl", 5)], False),
        ]:
            with self.subTest(responses=responses), \
                 patch.object(worker.os, "getuid", return_value=uid), \
                 patch.object(worker.subprocess, "check_output", side_effect=responses) as logind, \
                 patch.object(worker, "bazaar_opted_out", return_value=True) as settings:
                self.assertEqual(worker.main(), 0)
                self.assertEqual(settings.called, allowed)
                self.assertEqual(logind.call_args_list[0].args[0],
                                 ["/usr/bin/loginctl", "--no-pager", "show-user",
                                  "--property=Display", "--value", "--", str(uid)])
                if len(responses) == 2:
                    self.assertEqual(logind.call_args_list[1].args[0][-2:], ["--", "c17"])

    def test_metered_property(self):
        with tempfile.TemporaryDirectory() as tmp:
            busctl = Path(tmp, "busctl")
            busctl.write_text('#!/bin/sh\n[ "${*##* }" = Metered ] || exit 3\n'
                              'printf "%s\\n" "$REPLY"\nexit "$BUS_STATUS"\n')
            busctl.chmod(0o755)
            for reply, status, expected in [("v u 1", 0, 0), ("v u 3", 0, 0), ("v u 0", 0, 1),
                                             ("v u 2", 0, 1), ("v u 4", 0, 1), ("", 1, 1),
                                             ("v u 1", 1, 1), ("junk", 0, 1)]:
                with self.subTest(reply=reply, status=status):
                    result = subprocess.run([METER], env={"PATH": tmp, "REPLY": reply,
                                                          "BUS_STATUS": str(status)}, check=False)
                    self.assertEqual(result.returncode, expected)

    def test_opt_out_is_explicit_and_never_written(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            path = home / ".var/app" / worker.BAZAAR / "config/glib-2.0/settings/keyfile"
            self.assertFalse(worker.bazaar_opted_out(home))
            path.parent.mkdir(parents=True)
            for value, expected in [("other-flag=false", False), ("auto-update=true", False),
                                    ("auto-update=false", True)]:
                text = f"[io/github/kolunmi/Bazaar]\n{value}\n"
                path.write_text(text)
                self.assertEqual(worker.bazaar_opted_out(home), expected)
                self.assertEqual(path.read_text(), text)
            with patch.object(worker.Path, "home", return_value=home), \
                 patch.object(worker, "desktop_session", return_value=True), \
                 patch.object(worker, "metered") as probe:
                self.assertEqual(worker.main(), 0)
                probe.assert_not_called()

    def test_access_metadata_and_failure_to_compare(self):
        def metadata(extra):
            data = "[Application]\nname=org.example.Guarded\n" + extra
            keyfile = worker.GLib.KeyFile.new()
            keyfile.load_from_data(data, len(data), worker.GLib.KeyFileFlags.NONE)
            return keyfile

        class Operation:
            def get_ref(self):
                return "app/org.example.Guarded/x86_64/test"

            def get_operation_type(self):
                return worker.Flatpak.TransactionOperationType.UPDATE

            def get_old_metadata(self):
                return metadata("")

            def get_metadata(self):
                return metadata(addition)

        for addition in ("[Context]\nfilesystems=home;\n",
                         "[Context]\nfeatures=devel;\n",
                         "[Context]\npersistent=.data;\n",
                         "[Session Bus Policy]\norg.example.Session=talk\n",
                         "[System Bus Policy]\norg.example.System=talk\n",
                         "[Accessibility Bus Policy]\norg.example.Accessibility=talk\n",
                         "[USB Devices]\nenumerable-devices=all;\n",
                         "[Policy subsystem]\nkey=yes;\n",
                         "[X-DConf]\npaths=/io/example/;\n"):
            with self.subTest(addition=addition):
                self.assertFalse(worker.approved(Operation()))
        addition = "[Extra Data]\nsize=42\n"
        self.assertTrue(worker.approved(Operation()))
        for missing in (None, worker.GLib.KeyFile.new()):
            with patch.object(Operation, "get_old_metadata", return_value=missing):
                self.assertFalse(worker.approved(Operation()))
        with patch.object(Operation, "get_operation_type",
                          return_value=worker.Flatpak.TransactionOperationType.INSTALL):
            self.assertFalse(worker.approved(Operation()))

    def test_32bit_extension_metadata_name_can_differ_from_ref(self):
        def metadata(name):
            data = (f"[Runtime]\nname={name}\n"
                    "[ExtensionOf]\nref=runtime/org.freedesktop.Platform/x86_64/24.08\n")
            keyfile = worker.GLib.KeyFile.new()
            keyfile.load_from_data(data, len(data), worker.GLib.KeyFileFlags.NONE)
            return keyfile

        operation = Mock()
        operation.get_ref.return_value = "runtime/org.freedesktop.Platform.GL32.default/x86_64/24.08"
        operation.get_operation_type.return_value = worker.Flatpak.TransactionOperationType.UPDATE
        operation.get_old_metadata.return_value = metadata("org.freedesktop.Platform.GL.default")
        operation.get_metadata.return_value = metadata("org.freedesktop.Platform.GL.default")
        self.assertTrue(worker.approved(operation))
        operation.get_metadata.return_value = metadata("org.freedesktop.Platform.GL32.default")
        self.assertFalse(worker.approved(operation))

    def test_notice_only_for_new_held_set(self):
        ref = "app/org.example.Guarded/x86_64/test"
        old = {("user", ref, ref, "old")}
        new = {("user", ref, ref, "new")}
        with tempfile.TemporaryDirectory() as tmp, \
             patch.object(worker.subprocess, "run") as send:
            state_home = Path(tmp)
            worker.notify_held(old, state_home)
            worker.notify_held(set(), state_home)
            worker.notify_held(old, state_home)
            send.assert_called_once()
            worker.notify_held(new, state_home)
            self.assertEqual(send.call_count, 2)

    def test_update_and_hold_back(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            variables = {name: str(root / name) for name in (
                "HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME",
                "XDG_RUNTIME_DIR", "FLATPAK_USER_DIR", "FLATPAK_SYSTEM_DIR", "FLATPAK_CONFIG_DIR")}
            for value in variables.values():
                Path(value).mkdir(mode=0o700)
            payloads = root / "payloads"
            payloads.mkdir()
            handler = partial(http.server.SimpleHTTPRequestHandler, directory=payloads)
            with patch.dict(os.environ, variables), \
                 http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
                thread = Thread(target=server.serve_forever, daemon=True)
                thread.start()
                try:
                    self.exercise_remote(root, payloads, server.server_port)
                finally:
                    server.shutdown()
                    thread.join()

    def exercise_remote(self, root, payloads, port):
        repo, runtime = root / "remote", root / "runtime"
        platform = "org.example.SnowUpdates.Platform"
        arch = flatpak("--default-arch")
        (runtime / "usr").mkdir(parents=True)
        (runtime / "files").mkdir()
        (runtime / "metadata").write_text(f"[Runtime]\nname={platform}\n")
        flatpak("build-export", "--runtime", repo, runtime, "test")

        def publish(app, version, additional=""):
            build = root / app
            (build / "files").mkdir(parents=True, exist_ok=True)
            (build / "export").mkdir(exist_ok=True)
            (build / "files/version").write_text(version)
            (build / "metadata").write_text(
                f"[Application]\nname={app}\nruntime={platform}/{arch}/test\n"
                f"sdk={platform}/{arch}/test\ncommand=probe\n{additional}")
            flatpak("build-export", repo, build, "test")

        def extra_data(filename, content):
            (payloads / filename).write_bytes(content)
            return (f"\n[Extra Data]\nname=payload\nsize={len(content)}\n"
                    f"uri=http://127.0.0.1:{port}/{filename}\n"
                    f"checksum={hashlib.sha256(content).hexdigest()}\n")

        ordinary, guarded = "org.example.Ordinary", "org.example.Guarded"
        publish(ordinary, "same", extra_data("old", b"old"))
        publish(guarded, "same", extra_data("old", b"old"))
        # Prepare a disposable system installation without root/system-helper:
        # populate its path as a user installation, then let libflatpak open
        # that same repo through its system installation API.
        with patch.dict(os.environ, FLATPAK_USER_DIR=os.environ["FLATPAK_SYSTEM_DIR"]):
            flatpak("remote-add", "--user", "--no-gpg-verify", "fixture", repo.as_uri())
            flatpak("install", "--user", "--noninteractive", "fixture", platform)
        self.assertTrue(flatpak("info", "--system", "--show-commit", platform))

        # Only this disposable, locally generated fixture remote is unsigned.
        flatpak("remote-add", "--user", "--no-gpg-verify", "fixture", repo.as_uri())
        flatpak("install", "--user", "--noninteractive", "fixture", ordinary, guarded)
        self.assertNotIn(platform, flatpak("list", "--user", "--runtime", "--columns=application"))

        def commit(app):
            return flatpak("info", "--user", "--show-commit", app)

        ordinary_initial, guarded_initial = commit(ordinary), commit(guarded)
        publish(ordinary, "same", extra_data("new", b"new data"))
        publish(guarded, "same", extra_data("new", b"new data") + "\n[Context]\nshared=network;\n")

        with patch.object(worker, "desktop_session", return_value=True), \
             patch.object(worker, "metered", return_value=True), \
             patch.object(worker.Flatpak.Installation, "new_system") as system_installation, \
             patch.object(worker.Flatpak.Installation, "new_user") as user_installation:
            self.assertEqual(worker.main(), 0)
            system_installation.assert_not_called()
            user_installation.assert_not_called()
        with patch.object(worker, "metered", return_value=False):
            # Lose access to the remote, then retry after it returns.
            offline = repo.with_suffix(".offline")
            repo.rename(offline)
            try:
                worker.update(worker.Flatpak.Installation.new_user(), "user", set())
                self.assertEqual(commit(ordinary), ordinary_initial)
                self.assertEqual(commit(guarded), guarded_initial)
            finally:
                offline.rename(repo)
            held = set()
            self.assertTrue(worker.update(worker.Flatpak.Installation.new_user(), "user", held))
            self.assertNotEqual(commit(ordinary), ordinary_initial)
            deployment = Path(flatpak("info", "--user", "--show-location", ordinary))
            self.assertEqual((deployment / "files/extra/payload").read_bytes(), b"new data")
            self.assertEqual(commit(guarded), guarded_initial)
            guarded_ref = f"app/{guarded}/{arch}/test"
            pending_commit = flatpak("remote-info", "--user", "--show-commit", "fixture", guarded)
            self.assertEqual(held, {("user", guarded_ref, guarded_ref, pending_commit)})
        # Neither the metered guard nor the metadata guard is in the manual path.
        flatpak("update", "--user", "--noninteractive", guarded)
        self.assertNotEqual(commit(guarded), guarded_initial)


if __name__ == "__main__":
    unittest.main()
