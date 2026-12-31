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
from contextlib import contextmanager, redirect_stderr
from functools import partial
from io import StringIO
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
from gi.repository import Gio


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

    def test_only_bare_context_flags_can_be_reordered(self):
        def metadata(context):
            data = "[Application]\nname=org.example.Guarded\n[Context]\n" + context
            keyfile = worker.GLib.KeyFile.new()
            keyfile.load_from_data(data, len(data), worker.GLib.KeyFileFlags.NONE)
            return keyfile

        operation = Mock()
        operation.get_ref.return_value = "app/org.example.Guarded/x86_64/test"
        operation.get_operation_type.return_value = worker.Flatpak.TransactionOperationType.UPDATE
        for key, old, new, allowed in (
                ("shared", "network;ipc;", "ipc;network;", True),
                ("sockets", "x11;pulseaudio;", "pulseaudio;x11;", True),
                ("features", "devel;multiarch;", "multiarch;devel;", True),
                ("devices", "dri;kvm;", "kvm;dri;", True),
                ("sockets", "x11;!x11;", "!x11;x11;", False),
                ("sockets", "if:x11:!has-wayland;x11;", "x11;if:x11:!has-wayland;", False),
                ("filesystems", "home;!host:reset;", "!host:reset;home;", False),
        ):
            with self.subTest(key=key, old=old, new=new):
                operation.get_old_metadata.return_value = metadata(f"{key}={old}\n")
                operation.get_metadata.return_value = metadata(f"{key}={new}\n")
                self.assertEqual(worker.approved(operation), allowed)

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

    def test_sudo_group_gate(self):
        with patch.object(worker.grp, "getgrnam", return_value=Mock(gr_gid=27)) as group, \
             patch.object(worker.os, "getegid", return_value=1000), \
             patch.object(worker.os, "getgroups", return_value=[1000]) as groups:
            self.assertFalse(worker.in_sudo_group())
            groups.return_value = [27, 1000]
            self.assertTrue(worker.in_sudo_group())
            group.assert_called_with("sudo")
            group.side_effect = KeyError("sudo")
            self.assertFalse(worker.in_sudo_group())

    def test_denied_system_runtime_install_notifies_for_manual_update(self):
        app_ref = "app/org.example.MovingApp/x86_64/test"
        runtime_ref = "runtime/org.example.Platform/x86_64/new"
        types = worker.Flatpak.TransactionOperationType
        app_op = Mock(get_ref=Mock(return_value=app_ref),
                      get_operation_type=Mock(return_value=types.UPDATE))
        for method, branch in ((app_op.get_old_metadata, "old"), (app_op.get_metadata, "new")):
            data = f"[Application]\nname=org.example.MovingApp\nruntime=org.example.Platform/x86_64/{branch}\n"
            metadata = worker.GLib.KeyFile.new()
            metadata.load_from_data(data, len(data), worker.GLib.KeyFileFlags.NONE)
            method.return_value = metadata
        metadata = worker.GLib.KeyFile.new()
        data = "[Runtime]\nname=org.example.Platform\n"
        metadata.load_from_data(data, len(data), worker.GLib.KeyFileFlags.NONE)
        runtime_op = Mock(get_ref=Mock(return_value=runtime_ref),
                          get_operation_type=Mock(return_value=types.INSTALL),
                          get_related_to_ops=Mock(return_value=[app_op]),
                          get_commit=Mock(return_value="pending"),
                          get_metadata=Mock(return_value=metadata))
        system = Mock(list_installed_refs_for_update=Mock(return_value=[
            Mock(format_ref=Mock(return_value=app_ref)),
        ]))
        user = Mock(list_installed_refs_for_update=Mock(return_value=[]))
        for domain, code, denied in (
            (Gio.dbus_error_quark(), Gio.DBusError.ACCESS_DENIED, True),
            (Gio.io_error_quark(), Gio.IOErrorEnum.NO_SPACE, False),
        ):
            with self.subTest(code=code), tempfile.TemporaryDirectory() as state, \
                 patch.object(worker, "desktop_session", return_value=True), \
                 patch.object(worker, "bazaar_opted_out", return_value=False), \
                 patch.object(worker, "metered", return_value=False), \
                 patch.object(worker.Flatpak.Installation, "new_system", return_value=system), \
                 patch.object(worker.Flatpak.Installation, "new_user", return_value=user), \
                 patch.object(worker.GLib, "get_user_state_dir", return_value=state), \
                 patch.object(worker, "in_sudo_group", return_value=True), \
                 patch.object(worker.subprocess, "run") as send, \
                 patch.object(worker.Flatpak.Transaction, "new_for_installation") as create, \
                 redirect_stderr(StringIO()):
                transaction = create.return_value
                transaction.get_operations.return_value = [runtime_op, app_op]

                def run():
                    # Inject the error the helper supplies to operation-error
                    # before libflatpak wraps it in its transaction failure.
                    callbacks = dict(call.args for call in transaction.connect.call_args_list)
                    self.assertTrue(callbacks["ready-pre-auth"](transaction))
                    error = worker.GLib.Error.new_literal(domain, "fixture failure", code)
                    self.assertFalse(callbacks["operation-error"](transaction, runtime_op, error, 0))
                    raise worker.GLib.Error.new_literal(
                        worker.Flatpak.error_quark(), "Aborted due to failure", worker.Flatpak.Error.ABORTED)

                transaction.run.side_effect = run
                self.assertEqual(worker.main(), 0 if denied else 1)
                if denied:
                    send.assert_called_once_with(
                        ["/usr/bin/notify-send", "Flatpak updates need review",
                         "Open Bazaar to review and install these updates."], check=True, timeout=10)
                    marker = Path(state, "snow-flatpak-update/last-notified.json")
                    self.assertEqual(marker.read_text(), f'[["system", "{app_ref}", "{runtime_ref}", "pending"]]\n')
                else:
                    send.assert_not_called()

    @contextmanager
    def isolated_remote(self):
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
                    yield root, payloads, server.server_port
                finally:
                    server.shutdown()
                    thread.join()

    def test_update_and_hold_back(self):
        with self.isolated_remote() as (root, payloads, port):
            self.exercise_remote(root, payloads, port)

    def test_runtime_moves(self):
        for scope in ("user", "system"):
            cases = ["move", "eol", "pinned-eol", "app-access", "runtime-usb", "download", "space"]
            if scope == "system":
                cases.extend(("non-admin", "non-admin-extension"))
                if os.getuid() != 0:
                    cases.append("cleanup-denied")
            for case in cases:
                with self.subTest(scope=scope, case=case):
                    # libflatpak caches installation paths in-process. Use
                    # a new process for each pair of disposable installations.
                    result = subprocess.run(
                        [sys.executable, __file__, "--runtime-move", scope, case],
                        capture_output=True, text=True, timeout=30,
                    )
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def exercise_runtime_move(self, root, payloads, port, scope, case):
        repo = payloads / "remote"
        arch = flatpak("--default-arch")
        app, platform = "org.example.MovingApp", "org.example.Platform"
        extension = platform + ".Addon"
        app_extension = "org.example.Platform.Compat.i386"
        eol = case in {"eol", "pinned-eol", "download", "space", "cleanup-denied"}
        app_ref = f"app/{app}/{arch}/test"

        def runtime(name, branch, extra="", end_of_life=False, version="1"):
            build = root / (name + "-" + branch)
            (build / "usr").mkdir(parents=True, exist_ok=True)
            (build / "files").mkdir(exist_ok=True)
            (build / "files/version").write_text(branch + name + version)
            (build / "metadata").write_text(f"[Runtime]\nname={name}\n{extra}")
            options = ["--end-of-life=fixture retired"] if end_of_life else []
            flatpak("build-export", "--runtime", *options, repo, build, branch)

        def publish(branch, extra=""):
            build = root / app
            (build / "files").mkdir(parents=True, exist_ok=True)
            (build / "export").mkdir(exist_ok=True)
            (build / "files/version").write_text(branch)
            (build / "metadata").write_text(
                f"[Application]\nname={app}\nruntime={platform}/{arch}/{branch}\n"
                f"sdk={platform}/{arch}/{branch}\ncommand=probe\n"
                f"\n[Extension {app_extension}]\ndirectory=lib/compat\nversion={branch}\n{extra}")
            flatpak("build-export", repo, build, "test")

        def installed(ref):
            return subprocess.run(
                ["flatpak", "info", "--" + scope, "--show-ref", ref],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False,
            ).returncode == 0

        def app_commit():
            return flatpak("info", "--" + scope, "--show-commit", app)

        runtime(platform, "old", end_of_life=eol)
        runtime(app_extension, "old", f"\n[ExtensionOf]\nref={app_ref}\n")
        publish("old", "\n[Context]\nsockets=x11;pulseaudio;\nfeatures=multiarch;devel;\n")
        # Populate the fixture system path without the real system helper,
        # then exercise it through libflatpak's system installation API.
        install_dir = os.environ["FLATPAK_" + scope.upper() + "_DIR"]
        with patch.dict(os.environ, FLATPAK_USER_DIR=install_dir):
            url = f"http://127.0.0.1:{port}/remote" if case == "space" else repo.as_uri()
            flatpak("remote-add", "--user", "--no-gpg-verify", "fixture", url)
            if case == "pinned-eol":
                flatpak("install", "--user", "--noninteractive", "fixture", platform + "//old")
            flatpak("install", "--user", "--noninteractive", "fixture", app)
        initial = app_commit()
        old_ref = f"runtime/{platform}/{arch}/old"
        new_ref = f"runtime/{platform}/{arch}/new"
        extension_ref = f"runtime/{extension}/{arch}/new"
        app_extension_ref = f"runtime/{app_extension}/{arch}/new"
        self.assertTrue(installed(old_ref))
        self.assertTrue(installed(f"runtime/{app_extension}/{arch}/old"))
        self.assertFalse(installed(new_ref))

        if case == "eol":
            runtime(platform, "old", end_of_life=True, version="2")

        # The platform declares Context and bus policy like KDE. Neither
        # contributes to app permissions. USB queries are not reset.
        kde_context = ("\n[Context]\nshared=network;\nsockets=wayland;fallback-x11;\n"
                       "\n[Session Bus Policy]\norg.kde.StatusNotifierWatcher=talk\n")
        usb = "\n[USB Devices]\nenumerable-devices=all;\n" if case == "runtime-usb" else ""
        runtime(platform, "new", f"\n[Extension {extension}]\ndirectory=addon\n" + kde_context + usb)
        runtime(extension, "new", f"\n[ExtensionOf]\nref={new_ref}\n")
        runtime(app_extension, "new", f"\n[ExtensionOf]\nref={app_ref}\n")
        access = "\n[Context]\nsockets=pulseaudio;x11;\nfeatures=devel;multiarch;\n"
        if case == "app-access":
            access += "shared=network;\n"
        data = (f"\n[Extra Data]\nname=payload\nsize=3\n"
                f"uri=http://127.0.0.1:{port}/late\nchecksum={hashlib.sha256(b'new').hexdigest()}\n")
        publish("new", access + (data if case == "download" else ""))
        pending = flatpak("remote-info", "--" + scope, "--show-commit", "fixture", app)
        permission_case = case in {"app-access", "runtime-usb"}

        def new_installation():
            if scope == "user":
                return worker.Flatpak.Installation.new_user()
            if permission_case or os.getuid() == 0:
                return worker.Flatpak.Installation.new_system()
            # The unsigned fixture cannot install via the privileged helper.
            # Exercise the same transaction against a writable view of this
            # system path. The permission cases use the system API directly,
            # since review aborts before any helper call.
            return worker.Flatpak.Installation.new_for_path(Gio.File.new_for_path(install_dir), True)

        held = set()
        if case.startswith("non-admin"):
            if case == "non-admin-extension":
                with patch.dict(os.environ, FLATPAK_USER_DIR=install_dir):
                    flatpak("install", "--user", "--noninteractive", "fixture", new_ref, extension_ref)
                self.assertTrue(installed(new_ref))
                self.assertTrue(installed(extension_ref))
                self.assertFalse(installed(app_extension_ref))
                blocked = app_extension_ref
                missing = [app_extension_ref]
            else:
                with patch.dict(os.environ, FLATPAK_USER_DIR=install_dir):
                    flatpak("install", "--user", "--noninteractive", "fixture", extension_ref, app_extension_ref)
                blocked = new_ref
                missing = [new_ref]
            # Use real resolution; no operations (including pulls) may start.
            create = worker.Flatpak.Transaction.new_for_installation
            started = Mock(return_value=None)

            def observe(installation):
                transaction = create(installation)
                transaction.connect("new-operation", started)
                return transaction

            with patch.object(worker.Flatpak.Transaction, "new_for_installation", observe):
                self.assertTrue(worker.update(new_installation(), scope, held))
            started.assert_not_called()
            pending_ref = flatpak("remote-info", "--system", "--show-commit", "fixture", blocked)
            self.assertEqual(held, {(scope, app_ref, blocked, pending_ref)})
            self.assertEqual(app_commit(), initial)
            for ref in missing:
                self.assertFalse(installed(ref))
            # An administrator installs the dependency refs. The same
            # non-admin session can now update the app without the gate.
            with patch.dict(os.environ, FLATPAK_USER_DIR=install_dir):
                flatpak("install", "--user", "--noninteractive", "fixture", *missing)
            held.clear()

        if permission_case:
            blocked = app_ref if case == "app-access" else new_ref
            blocked_commit = flatpak("remote-info", "--" + scope, "--show-commit", "fixture", blocked)
            self.assertTrue(worker.update(new_installation(), scope, held))
            self.assertEqual(held, {(scope, app_ref, blocked, blocked_commit)})
            self.assertEqual(app_commit(), initial)
            self.assertTrue(installed(old_ref))
            self.assertFalse(installed(new_ref))
            self.assertFalse(installed(app_extension_ref))
            return

        if case in {"space", "download"}:
            # Exercise OSTree's real reserve check without filling the host
            # filesystem. For download failure, return HTTP 404 for extra data
            # after libflatpak has resolved and approved the transaction.
            config = Path(install_dir, "repo/config")
            original = config.read_text()
            if case == "space":
                settings = worker.GLib.KeyFile.new()
                settings.load_from_file(str(config), worker.GLib.KeyFileFlags.NONE)
                settings.set_string("core", "min-free-space-size", "999TB")
                settings.set_integer("core", "min-free-space-percent", 0)
                config.write_text(settings.to_data()[0])
            error = StringIO()
            with redirect_stderr(error):
                self.assertFalse(worker.update(new_installation(), scope, held))
            self.assertIn("min-free-space" if case == "space" else "404", error.getvalue())
            self.assertFalse(held)
            self.assertEqual(app_commit(), initial)
            self.assertTrue(installed(old_ref))
            if case == "space":
                config.write_text(original)
            else:
                (payloads / "late").write_bytes(b"new")

        if case == "cleanup-denied":
            # Make only removal of the old runtime fail, not deployment of
            # the app or its new runtime. No root or system Polkit needed.
            old_dir = Path(install_dir, old_ref)
            mode = old_dir.stat().st_mode
            old_dir.chmod(0o555)
            error = StringIO()
            try:
                with redirect_stderr(error):
                    self.assertTrue(worker.update(new_installation(), scope, held))
                self.assertIn(f"{old_ref}: runtime cleanup failed", error.getvalue())
            finally:
                old_dir.chmod(mode)
        elif case == "eol":
            # Make the order deterministic: the moving app prunes the old
            # runtime before the loop reaches its pending update.
            list_updates = worker.Flatpak.Installation.list_installed_refs_for_update

            def app_first(installation):
                candidates = sorted(list_updates(installation), key=lambda ref: ref.format_ref())
                self.assertEqual([ref.format_ref() for ref in candidates], [app_ref, old_ref])
                return candidates

            with patch.object(worker.Flatpak.Installation, "list_installed_refs_for_update", app_first):
                self.assertTrue(worker.update(new_installation(), scope, held))
        else:
            self.assertTrue(worker.update(new_installation(), scope, held))
        self.assertFalse(held)
        self.assertEqual(app_commit(), pending)
        self.assertTrue(installed(new_ref))
        self.assertTrue(installed(extension_ref))
        self.assertTrue(installed(app_extension_ref))
        # Only an unpinned EOL runtime made unused by the successful move
        # is pruned. The same ref, explicitly installed, stays pinned.
        self.assertEqual(installed(old_ref), case in {"move", "pinned-eol", "cleanup-denied"} or case.startswith("non-admin"))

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
    if len(sys.argv) == 4 and sys.argv[1] == "--runtime-move":
        test = UpdateTest()
        scope, case = sys.argv[2:]
        with test.isolated_remote() as (root, payloads, port), \
             patch.object(worker, "metered", return_value=False), \
             patch.object(worker, "in_sudo_group", return_value=(scope == "system" and not case.startswith("non-admin"))):
            test.exercise_runtime_move(root, payloads, port, scope, case)
    else:
        unittest.main()
