#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Execute the ISO wrapper with fake terminal, compiler, loader and nmtui."""
import fcntl
import json
import os
import re
from pathlib import Path
import subprocess
import tempfile
import time
import unittest


SOURCE = Path(__file__).resolve().parents[1] / "shared/firn-installer/tree/usr/bin/firn-wifi"
# Same ordered contract as TestConsoleLayoutContract in Firn.
LAYOUTS = "us de de:nodeadkeys fr gb us:intl es it pt br nl pl se no dk fi cz jp".split()
FAKE = """#!/usr/bin/python3
import json
import os
from pathlib import Path
import sys
import time

name = Path(sys.argv[0]).name
args = sys.argv[1:]
if name == 'tty':
    print(os.environ.get('TTY', '/dev/tty2'))
    sys.exit(0)
with open(os.environ['LOG'], 'a') as f:
    f.write(json.dumps([name, args]) + '\\n')
if name == 'ckbcomp':
    assert args[:2] == ['-model', 'pc105']
    if args[2] == os.environ.get('FAIL_COMPILE'):
        sys.exit(1)
    print(' '.join(args[2:]))
    if args[2] == 'br':
        print('keycode 89 = slash')
    if args[2] == 'jp':
        print('keycode 89 = backslash')
        print('keycode 124 = backslash')
elif name == 'loadkeys':
    assert args == ['-C', os.environ.get('TTY', '/dev/tty2'), '-u', '-c', '-']
    mapping, *rows, compose = sys.stdin.read().splitlines()
    assert compose == 'compose as usual'
    with open(os.environ['LOG'], 'a') as f:
        f.write(json.dumps(['map', mapping]) + '\\n')
        if os.environ.get('LOG_MAP_ROWS'):
            f.write(json.dumps(['rows', rows]) + '\\n')
    if mapping == os.environ.get('FAIL_LOAD'):
        sys.exit(1)
elif name == 'nmtui':
    assert args == ['connect'] and os.environ['TERM'] == 'linux'
    if os.environ.get('WAIT_NMTUI'):
        assert os.read(0, 1) == b'x', 'nmtui lost its terminal input'
        Path(os.environ['WAIT_NMTUI']).touch()
        while True:
            time.sleep(1)
    sys.exit(int(os.environ.get('NMTUI_STATUS', '0')))
"""


class WiFiTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.log = self.root / "log"
        self.lock = self.root / "lock"
        self.assertTrue(os.access(SOURCE, os.X_OK), "the ISO wrapper is not executable")
        script = SOURCE.read_text().replace("/run/firn-console-keymap.lock", str(self.lock))
        for name in ("tty", "ckbcomp", "loadkeys", "nmtui"):
            fake = self.root / name
            fake.write_text(FAKE)
            fake.chmod(0o755)
            script = script.replace("/usr/bin/" + name, str(fake))
        self.script = self.root / "firn-wifi"
        self.script.write_text(script)
        self.script.chmod(0o755)

    def invoke(self, layout, **env):
        self.log.unlink(missing_ok=True)
        result = subprocess.run([self.script, layout], text=True, capture_output=True, timeout=5,
                                env={**os.environ, "LOG": str(self.log), **env})
        events = [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []
        return result, events

    def test_layout_contract(self):
        # Pin the whole positive case pattern, not just a sample of layouts.
        case = re.search(r'^case "\$\{1:-\}" in\n(.*?)^esac$', SOURCE.read_text(), re.M | re.S)
        self.assertIsNotNone(case)
        allow, deny = case[1].strip().splitlines()
        self.assertEqual(allow, "|".join(LAYOUTS) + ") ;;")
        self.assertTrue(deny.strip().startswith("*) "))
        for spec in LAYOUTS:
            with self.subTest(spec=spec):
                result, events = self.invoke(spec)
                self.assertEqual(result.returncode, 0, result.stderr)
                args = spec.split(":")
                self.assertEqual(events, [
                    ["ckbcomp", ["-model", "pc105", "us"]],
                    ["ckbcomp", ["-model", "pc105", *args]],
                    ["loadkeys", ["-C", "/dev/tty2", "-u", "-c", "-"]], ["map", " ".join(args)],
                    ["nmtui", ["connect"]],
                    ["loadkeys", ["-C", "/dev/tty2", "-u", "-c", "-"]], ["map", "us"],
                ])

    def test_us_clears_abnt2_and_jis_keys_even_after_a_failed_load(self):
        clear = ["keycode 89 = VoidSymbol", "keycode 124 = VoidSymbol"]
        for spec, selected, fail in (
            ("br", ["keycode 89 = slash"], False),
            ("jp", ["keycode 89 = backslash", "keycode 124 = backslash"], False),
            ("jp", ["keycode 89 = backslash", "keycode 124 = backslash"], True),
            ("us", clear, False),
        ):
            with self.subTest(spec=spec, fail=fail):
                result, events = self.invoke(spec, LOG_MAP_ROWS="1", FAIL_LOAD=spec if fail else "")
                self.assertEqual(result.returncode, int(fail), result.stderr)
                self.assertEqual([value for kind, value in events if kind == "rows"], [selected, clear])

    def test_loads_selected_variant_for_nmtui_and_restores_us(self):
        for status in ("0", "1", "130"):
            with self.subTest(nmtui=status):
                result, events = self.invoke("de:nodeadkeys", NMTUI_STATUS=status)
                self.assertEqual(result.returncode, int(status), result.stderr)
                self.assertEqual(events, [
                    ["ckbcomp", ["-model", "pc105", "us"]],
                    ["ckbcomp", ["-model", "pc105", "de", "nodeadkeys"]],
                    ["loadkeys", ["-C", "/dev/tty2", "-u", "-c", "-"]], ["map", "de nodeadkeys"],
                    ["nmtui", ["connect"]],
                    ["loadkeys", ["-C", "/dev/tty2", "-u", "-c", "-"]], ["map", "us"],
                ])

    def test_term_stops_nmtui_and_restores_us(self):
        ready = self.root / "ready"
        env = {**os.environ, "LOG": str(self.log), "WAIT_NMTUI": str(ready)}
        with subprocess.Popen([self.script, "fr"], env=env, stdin=subprocess.PIPE,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as wifi:
            try:
                wifi.stdin.write(b"x")
                wifi.stdin.flush()
                until = time.monotonic() + 4
                while not ready.exists() and wifi.poll() is None and time.monotonic() < until:
                    time.sleep(0.01)
                self.assertTrue(ready.exists(), "fake nmtui did not receive input")
                wifi.terminate()
                self.assertEqual(wifi.wait(timeout=4), 143)
            finally:
                if wifi.poll() is None:
                    wifi.terminate()
        self.assertEqual(json.loads(self.log.read_text().splitlines()[-1]), ["map", "us"])

    def test_failed_map_does_not_prompt(self):
        for env, maps in (({"FAIL_COMPILE": "fr"}, []), ({"FAIL_LOAD": "fr"}, ["fr", "us"])):
            with self.subTest(env=env):
                result, events = self.invoke("fr", **env)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Retry or plug in Ethernet", result.stderr)
                self.assertNotIn("nmtui", [name for name, _ in events])
                self.assertEqual([m for name, m in events if name == "map"], maps)

    def test_failed_restore_requires_restart(self):
        result, events = self.invoke("fr", FAIL_LOAD="us")
        self.assertIn(["nmtui", ["connect"]], events)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Restart the installer before typing passwords", result.stderr)

    def test_rejects_client_ttys_and_unknown_layout_before_changing_maps(self):
        for tty in ("/dev/ttyS0", "/dev/pts/0", "/dev/tty0", "/dev/tty64"):
            with self.subTest(tty=tty):
                result, events = self.invoke("de", TTY=tty)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(events, [])
        for spec in ("ru", "us:unknown", "de;unexpected"):
            with self.subTest(spec=spec):
                result, events = self.invoke(spec)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("run firn-wifi us", result.stderr)
                self.assertIn("or plug in Ethernet", result.stderr)
                self.assertEqual(events, [])

    def test_busy_vt_neither_compiles_nor_changes_maps(self):
        with self.lock.open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            result, events = self.invoke("de")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("keyboard is busy", result.stderr)
        self.assertEqual(events, [])


if __name__ == "__main__":
    unittest.main()
