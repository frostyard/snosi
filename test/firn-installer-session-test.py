#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Run the live launchers with fake compositor, audio and UI executables."""
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import tempfile
import textwrap
import time
import unittest


ROOT = Path(os.environ.get("SNOSI_SESSION_TEST_ROOT", Path(__file__).resolve().parents[1]))
SESSION = ROOT / "shared/firn-installer/tree/usr/lib/firn"


class SessionTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)
        for program in ("cage", "dbus-run-session", "ls", "udevadm", "pipewire",
                        "pw-cli", "wireplumber", "wpctl", "gdbus", "orca",
                        "speech-dispatcher", "firn-gui"):
            self.install(program, textwrap.dedent(FAKE))
        (self.path / "runtime").mkdir()
        self.env = {**os.environ, "PATH": str(self.path) + ":/usr/bin:/bin",
                    "STATE": str(self.path), "XDG_RUNTIME_DIR": str(self.path / "runtime"),
                    "NO_AT_BRIDGE": "1", "HOME": str(self.path),
                    "GDK_BACKEND": "wayland", "WAYLAND_DISPLAY": "wayland-0",
                    "DISPLAY": ":0"}
        self.env.pop("FIRN_SCREEN_READER", None)
        self.env.pop("XDG_DATA_HOME", None)
        self.addCleanup(self.stop_fake_dispatcher)

    def stop_fake_dispatcher(self):
        pidfile = self.path / "dispatcher.pid"
        if pidfile.exists():
            try:
                os.killpg(int(pidfile.read_text()), signal.SIGKILL)
            except ProcessLookupError:
                pass

    def install(self, name, text):
        p = self.path / name
        p.write_text(text)
        p.chmod(0o755)
        return p

    def launcher(self, name):
        # Swap only external resources; the actual shell branch and process
        # startup/exec behavior run unchanged. Leave the real shebang alone.
        shebang, body = (SESSION / name).read_text().split("\n", 1)
        return self.install(name, shebang + "\n" + body.replace(
            "/usr/bin/", str(self.path) + "/").replace(
                str(self.path / "python3"), "/usr/bin/python3").replace(
                "/usr/lib/firn/firn-gui-keyboard.py", str(SESSION / "firn-gui-keyboard.py")).replace(
                "/proc/cmdline", str(self.path / "cmdline")))

    def test_ordinary_and_speech_boot_routes(self):
        launcher = self.launcher("firn-gui-session")
        cage = str(self.path / "cage")
        ordinary = ["1", "wayland", None, [cage, "-d", "-s", "--", str(self.path / "firn-gui"), "--kiosk"]]
        speech = [None, "wayland", None, [str(self.path / "dbus-run-session"), "--", cage, "-d", "-s", "--",
                         "/usr/lib/firn/firn-gui-speech"]]
        for cmdline, expected in (
            ("quiet systemd.unit=firn-graphical.target", ordinary),
            ("firn.speech=0 xfirn.speech=1 firn.speech=10", ordinary),
            ("firn.speech=1", speech),
            ("quiet firn.speech=1 systemd.unit=firn-graphical.target", speech),
        ):
            with self.subTest(cmdline=cmdline):
                (self.path / "cmdline").write_text(cmdline + "\n")
                result = subprocess.run([launcher], env=self.env, timeout=3,
                                        check=True, text=True, capture_output=True)
                self.assertEqual(json.loads(result.stdout), expected)

    def test_restart_round_trip(self):
        launcher = self.launcher("firn-gui-session")
        (self.path / "cmdline").write_text("quiet\n")
        env = {**self.env, "KEYBOARD_TEST": "1", "XKB_DEFAULT_LAYOUT": "ru"}
        for fail in ("0", "1"):
            with self.subTest(failed_relaunch=fail):
                (self.path / "step").unlink(missing_ok=True)
                (self.path / "generations").unlink(missing_ok=True)
                result = subprocess.run([launcher], env={**env, "KEYBOARD_TEST_FAIL": fail},
                                        timeout=8, check=True, text=True, capture_output=True)
                self.assertEqual(result.stdout.splitlines(), ["us::pc105", "de:nodeadkeys:pc105", "us::pc105"])
                # The dummy choices are round-tripped by the child but must
                # not appear in a stream captured by the systemd journal.
                self.assertNotIn("private-choice", result.stdout + result.stderr)
                paths = (self.path / "generations").read_text().splitlines()
                self.assertEqual(len(set(paths)), 3)
                self.assertEqual(list((self.path / "runtime").iterdir()), [])

    def test_keyboard_waits_for_client_eof(self):
        launcher = self.launcher("firn-gui-session")
        (self.path / "cmdline").write_text("quiet\n")
        subprocess.run([launcher], env={**self.env, "KEYBOARD_TEST": "eof"},
                       timeout=8, check=True)

    def start_speech(self, *, wait_for_orca=False, **kwargs):
        env = dict(self.env)
        if wait_for_orca:
            env["FAKE_FIRN_WAIT_FOR_ORCA"] = "1"
        p = subprocess.Popen([self.launcher("firn-gui-speech")], env=env,
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, start_new_session=True, **kwargs)

        def stop():
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            p.wait(timeout=3)

        self.addCleanup(stop)
        return p

    def test_speech_launcher_enables_accessibility_and_starts_orca(self):
        self.assertEqual(self.start_speech(wait_for_orca=True).wait(timeout=9), 0)
        self.assertEqual(self.call_args("gdbus"), [
            "call", "--session", "--timeout", "3", "--dest", "org.a11y.Bus",
            "--object-path", "/org/a11y/bus", "--method", "org.freedesktop.DBus.Properties.Set",
            "org.a11y.Status", "ScreenReaderEnabled", "<true>",
        ])
        self.assertEqual(self.call_args("orca"), ["--enable", "speech"])
        self.assertEqual(self.call_args("firn-gui"), ["--kiosk"])

    def test_speech_uses_x11_and_keeps_passwords_masked(self):
        self.env["XDG_DATA_HOME"] = str(self.path / "custom-data")
        self.env.setdefault("FAKE_ORCA_DELAY", "0.3")  # Orca can take longer to start than Firn.
        self.assertEqual(self.start_speech(wait_for_orca=True).wait(timeout=9), 0)
        for name, flag in (("orca", None), ("firn-gui", "1")):
            with self.subTest(name=name):
                state = json.loads((self.path / f"{name}.env.json").read_text())
                self.assertEqual(state, ["x11", ":0", None, flag])
        self.assertEqual((self.path / "orca-prefs-at-start").read_text(),
                         "from orca import settings\nsettings.enableKeyEcho = False\n")

    def call_args(self, name):
        record = self.path / f"{name}.json"
        self.assertTrue(record.exists(), f"{name} was not started")
        return json.loads(record.read_text())

    def test_pipewire_is_ready_before_wireplumber_starts(self):
        self.env["READY_DELAY"] = "0.5"
        self.assertEqual(self.start_speech().wait(timeout=9), 0)
        self.assertFalse((self.path / "early-wireplumber").exists(),
                         "WirePlumber tried the server before it was ready")
        self.assertTrue((self.path / "default-sink").exists())
        self.assertTrue((self.path / "firn-saw-route").exists())

    def test_quit_reaps_dispatcher_even_when_it_ignores_term(self):
        self.env["STUBBORN_DISPATCHER"] = "1"
        self.assertEqual(self.start_speech().wait(timeout=9), 0)
        self.assertTrue((self.path / "firn-saw-dispatcher").exists(),
                        "Orca's speech socket was not ready before Firn opened")
        pid = int((self.path / "dispatcher.pid").read_text())
        with self.assertRaises(ProcessLookupError):
            os.kill(pid, 0)

    def test_only_firn_keeps_cage_exit_pipe(self):
        # Use an arbitrary inherited descriptor, not a Cage version's fd
        # number. Like Cage, wait for EOF while the helpers are still alive.
        read_fd, write_fd = os.pipe()
        self.addCleanup(os.close, read_fd)
        self.env["NOTIFY_FD"] = str(write_fd)
        try:
            firn = self.start_speech(pass_fds=(write_fd,))
        finally:
            os.close(write_fd)
        self.assertEqual(firn.wait(timeout=9), 0)
        self.assertTrue((self.path / "firn-has-pipe").exists(),
                        "Firn never inherited Cage's exit pipe")
        self.assertTrue(select.select([read_fd], [], [], 1)[0],
                        "an audio or reader helper kept Cage's exit pipe open")
        self.assertEqual(os.read(read_fd, 1), b"")


FAKE = """\
#!/usr/bin/python3
import json
import os
from pathlib import Path
import select
import signal
import socket
import sys
import time

name = Path(sys.argv[0]).name
state = Path(os.environ["STATE"])
if name in ("gdbus", "orca", "firn-gui"):
    if name != "gdbus":
        (state / f"{name}.env.json").write_text(json.dumps([
            os.environ.get(key) for key in
            ("GDK_BACKEND", "DISPLAY", "WAYLAND_DISPLAY", "FIRN_SCREEN_READER")
        ]))
    if name == "orca":
        time.sleep(float(os.environ.get("FAKE_ORCA_DELAY", "0")))
        data = Path(os.environ.get("XDG_DATA_HOME", ""))
        if not data.is_absolute():
            data = Path.home() / ".local/share"
        prefs = data / "orca/orca-customizations.py"
        (state / "orca-prefs-at-start").write_text(prefs.read_text() if prefs.exists() else "")
    record = state / f"{name}.pending"
    record.write_text(json.dumps(sys.argv[1:]))
    record.rename(state / f"{name}.json")
if name in ("ls", "udevadm", "gdbus"):
    sys.exit(0)
if name == "cage" and os.environ.get("KEYBOARD_TEST"):
    address = os.environ["FIRN_KEYBOARD_SOCKET_V1"]
    def exchange(header, payload=b"", *, pause=False):
        with socket.socket(socket.AF_UNIX) as c:
            c.settimeout(3)
            c.connect(address)
            c.sendall(header + b"\\n")
            if pause:
                assert not select.select([c], [], [], 0.2)[0], (header, "reply before EOF")
            # Firn makes a separate Write even for a zero-length payload.
            assert c.send(payload) == len(payload)
            c.shutdown(socket.SHUT_WR)
            with c.makefile("rb") as response:
                return response.read()
    if os.environ["KEYBOARD_TEST"] == "eof":
        # An incomplete restore must neither get an answer nor consume state.
        with socket.socket(socket.AF_UNIX) as c:
            c.settimeout(3)
            c.connect(address)
            c.sendall(b"restore\\n")
            assert c.recv(1) == b"", "restore answered before the client closed its write side"
        assert exchange(b"restore", pause=True) == b"us\\n"
        assert exchange(b"ready", pause=True) == b"ok"
        assert exchange(b"check fr", pause=True) == b"ok"
        sys.exit(0)
    layout, variant, model = (os.environ[k] for k in
        ("XKB_DEFAULT_LAYOUT", "XKB_DEFAULT_VARIANT", "XKB_DEFAULT_MODEL"))
    print(f"{layout}:{variant}:{model}")
    with (state / "generations").open("a") as log:
        log.write(os.environ["XDG_RUNTIME_DIR"] + "\\n")
    fail = os.environ.get("KEYBOARD_TEST_FAIL") == "1"
    if fail and layout == "de":
        sys.exit(1)  # Cage failed before the new window opened
    prior = exchange(b"restore")
    assert exchange(b"restore") == b"no", "choices cannot be read twice in one generation"
    assert exchange(b"ready") == b"ok"
    step = state / "step"
    if not step.exists():
        assert prior == b"us\\n"
        assert exchange(b"check custom") == b"no"
        assert exchange(b"check de:missing-variant-for-test") == b"no"
        assert exchange(b"check fr") == b"ok"
        assert exchange(b"switch de:nodeadkeys", b"private-choice") == b"ok"
        step.touch()
    elif layout == "de":
        assert prior == b"de:nodeadkeys\\nprivate-choice"
        assert exchange(b"switch us", b"private-choice") == b"ok"
    else:
        assert prior == (b"fallback-us\\nprivate-choice" if fail else b"us\\nprivate-choice")
    assert not any("private-choice" in value for value in os.environ.values())
elif name in ("dbus-run-session", "cage"):
    print(json.dumps([os.environ.get("NO_AT_BRIDGE"), os.environ.get("GDK_BACKEND"),
                      os.environ.get("FIRN_SCREEN_READER"), sys.argv]))
elif name == "pipewire":
    time.sleep(float(os.environ.get("READY_DELAY", "0")))
    (state / "server-ready").touch()
    time.sleep(30)
elif name == "pw-cli":
    sys.exit(not (state / "server-ready").exists())
elif name == "wireplumber":
    if not (state / "server-ready").exists():
        (state / "early-wireplumber").touch()
        sys.exit(69)
    (state / "default-sink").touch()
    time.sleep(30)
elif name == "wpctl":
    sys.exit(not (state / "default-sink").exists())
elif name == "orca":
    time.sleep(30)
elif name == "speech-dispatcher":
    assert sys.argv[1:] == ["--run-single", "--timeout", "0"]
    (state / "dispatcher.pid").write_text(str(os.getpid()))
    if os.environ.get("STUBBORN_DISPATCHER"):
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
    directory = Path(os.environ["XDG_RUNTIME_DIR"]) / "speech-dispatcher"
    directory.mkdir(exist_ok=True)
    with socket.socket(socket.AF_UNIX) as server:
        server.bind(str(directory / "speechd.sock"))
        server.listen()
        time.sleep(30)
elif name == "firn-gui":
    if os.environ.get("FAKE_FIRN_WAIT_FOR_ORCA"):
        # The real launcher reaps Orca when Firn exits. For tests that
        # inspect Orca, keep this instant Firn stub alive until the fake
        # Orca atomically publishes its completed startup record.
        record = state / "orca.json"
        deadline = time.monotonic() + 3
        while not record.exists() and time.monotonic() < deadline:
            time.sleep(0.01)
        if not record.exists():
            sys.exit("fake Orca did not record startup before fake Firn exited")
    if (state / "runtime" / "speech-dispatcher" / "speechd.sock").is_socket():
        (state / "firn-saw-dispatcher").touch()
    if "NOTIFY_FD" in os.environ:
        os.fstat(int(os.environ["NOTIFY_FD"]))
        (state / "firn-has-pipe").touch()
    if (state / "default-sink").exists():
        (state / "firn-saw-route").touch()
"""


if __name__ == "__main__":
    unittest.main()
