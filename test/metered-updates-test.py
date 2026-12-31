#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Exercise the installed timer dispatcher without a system bus or root."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SNOW_USR = ROOT / "shared/snow/tree/usr"
BASE = ROOT / "mkosi.images/base/mkosi.extra"
DISPATCH = SNOW_USR / "libexec/snosi-update-unmetered"
PROBE = BASE / "usr/libexec/snosi-network-is-metered"
BREW_UNITS = ("brew-update", "brew-upgrade")
DROP_IN_UNITS = ("bootc-update-stage", "updex-update")
UNITS = DROP_IN_UNITS + BREW_UNITS


class MeteredUpdates(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        # Model the built image: base and Snow files share /usr/libexec.
        self.dispatch = self.work / DISPATCH.name
        shutil.copy2(DISPATCH, self.dispatch)
        shutil.copy2(PROBE, self.work / PROBE.name)
        self.record = self.work / "calls"
        self.notice = self.work / "deferred"
        self.env = {**os.environ, "PATH": f"{self.work}:{os.defpath}",
                    "RUNTIME_DIRECTORY": temp.name, "CALLS": str(self.record)}
        self.stub("busctl", '''
[ "$#" -eq 11 ] &&
[ "$1" = --system ] && [ "$2" = --timeout=2s ] && [ "$3" = --auto-start=no ] &&
[ "$4" = call ] && [ "$5" = org.freedesktop.NetworkManager ] &&
[ "$6" = /org/freedesktop/NetworkManager ] && [ "$7" = org.freedesktop.DBus.Properties ] &&
[ "$8" = Get ] && [ "$9" = ss ] && [ "${10}" = org.freedesktop.NetworkManager ] &&
[ "${11}" = Metered ] || exit 99
printf 'query\\n' >>"$CALLS"
printf '%s\\n' "$REPLY"
exit "$BUS_RC"
''')
        self.stub("systemctl", '''
printf '%s\\n' "$*" >>"$CALLS"
case "$1" in
    start) exit "${SYSTEMCTL_RC:-0}" ;;
    is-failed) exit "${FAILED_RC:-1}" ;;
    *) exit 99 ;;
esac
''')

    def stub(self, name, body):
        p = self.work / name
        p.write_text("#!/bin/sh\n" + body)
        p.chmod(0o755)

    def scheduled_run(self, unit, reply, bus_rc=0, start_rc=0, failed_rc=1):
        self.record.unlink(missing_ok=True)
        result = subprocess.run([self.dispatch, unit], text=True, capture_output=True,
                                env={**self.env, "REPLY": reply, "BUS_RC": str(bus_rc),
                                     "SYSTEMCTL_RC": str(start_rc), "FAILED_RC": str(failed_rc)}, timeout=5)
        return result, self.record.read_text().splitlines()

    def test_all_timers_defer_and_retry(self):
        for unit in UNITS:
            for metered in ("v u 1", "v u 3"):
                with self.subTest(unit=unit, metered=metered):
                    result, calls = self.scheduled_run(unit, metered)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(calls, ["query"])
                    self.assertIn(f"Automatic {unit} deferred", result.stdout)
                    self.assertIn("next scheduled run", result.stdout)
                    self.assertTrue(self.notice.is_file())

                    result, calls = self.scheduled_run(unit, "v u 2")
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(calls, ["query", f"start {unit}.service"])
                    self.assertNotIn("deferred", result.stdout)
                    self.assertFalse(self.notice.exists())

    def test_fail_open(self):
        for reply, rc in (("v u 0", 0), ("v u 4", 0), ("v u 9", 0), ("v i 1", 0),
                          ("u 1", 0), ("v u 1 extra", 0),
                          ("", 1), ("v u 1", 1), ("", 124)):
            with self.subTest(reply=reply, rc=rc):
                result, calls = self.scheduled_run("bootc-update-stage", reply, rc)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(calls, ["query", "start bootc-update-stage.service"])
                self.assertFalse(self.notice.exists())
        no_busctl = subprocess.run([PROBE], env={"PATH": str(self.work / "empty")},
                                  capture_output=True, timeout=5)
        self.assertEqual(no_busctl.returncode, 1)

    def test_dispatch_failure_without_duplicate_unit_failure(self):
        for failed_rc, dispatch_rc in ((1, 1), (0, 0)):
            with self.subTest(failed_rc=failed_rc):
                result, calls = self.scheduled_run("brew-upgrade", "v u 2", start_rc=1,
                                                   failed_rc=failed_rc)
                self.assertEqual(result.returncode, dispatch_rc)
                self.assertEqual(calls, ["query", "start brew-upgrade.service",
                                         "is-failed --quiet brew-upgrade.service"])

    def test_product_and_timer_wiring(self):
        providers = subprocess.check_output(
            ["git", "ls-files", ":(glob)**/usr/libexec/snosi-network-is-metered"],
            cwd=ROOT, text=True).splitlines()
        self.assertEqual(providers, [PROBE.relative_to(ROOT).as_posix()])
        system = SNOW_USR / "lib/systemd/system"
        service = (system / "snosi-update-unmetered@.service").read_text()
        self.assertIn("Type=oneshot\n", service)
        self.assertIn("ExecStart=/usr/libexec/snosi-update-unmetered %i\n", service)
        self.assertIn("RuntimeDirectory=snosi-update-unmetered/%i\n", service)
        self.assertIn("RuntimeDirectoryPreserve=yes\n", service)
        for unit in UNITS:
            timer_path = (f"{unit}.timer.d/10-metered.conf" if unit in DROP_IN_UNITS
                          else f"{unit}.timer")
            timer = (system / timer_path).read_text()
            self.assertIn(f"[Timer]\nUnit=snosi-update-unmetered@{unit}.service\n", timer)
            if unit == "updex-update":
                # The manual service comes from the deb, not the Snow tree.
                self.assertFalse((system / f"{unit}.service").exists())
                self.assertFalse((system / f"{unit}.service.d").exists())
            else:
                manual = (BASE / "usr/lib/systemd/system" if unit == "bootc-update-stage"
                          else system) / f"{unit}.service"
                self.assertNotIn("snosi-update-unmetered", manual.read_text())
        for image in ("snow", "snowfield", "floe", "sundog"):
            profile = (ROOT / f"mkosi.profiles/{image}/mkosi.conf").read_text()
            self.assertEqual("Include=%D/shared/composition/snow/mkosi.conf\n" in profile,
                             image in ("snow", "snowfield"))
        composition = (ROOT / "shared/composition/snow/mkosi.conf").read_text()
        self.assertIn("ExtraTrees=%D/shared/snow/tree\n", composition)
        base_timer = BASE / "usr/lib/systemd/system/bootc-update-stage.timer"
        self.assertNotIn("Unit=", base_timer.read_text())
        floe = ROOT / "shared/floe/tree/usr/lib/systemd/system"
        for unit in BREW_UNITS:
            self.assertNotIn("Unit=", (floe / f"{unit}.timer").read_text())

    def test_login_notice_is_not_a_successful_check(self):
        result, _ = self.scheduled_run("bootc-update-stage", "v u 1")
        self.assertEqual(result.returncode, 0)
        check = self.work / "update-check"
        check.write_text("outcome=current\nchecked_at=earlier\n")
        motd = (BASE / "etc/update-motd.d/86-bootc-update-staged").read_text()
        motd = motd.replace("/run/snosi/update-check", str(check)).replace(
            "/run/snosi/update-staged", str(self.work / "update-staged")).replace(
            "/run/snosi-update-unmetered/bootc-update-stage/deferred", str(self.notice))
        out = subprocess.check_output(["/bin/sh", "-c", motd], text=True, env=self.env)
        self.assertIn("deferred on a metered connection", out)
        self.assertNotIn("is up to date", out)
        self.assertIn("Homebrew and feature update deferrals appear only in the journal", out)
        self.assertIn("sudo systemctl start bootc-update-stage.service", out)


if __name__ == "__main__":
    unittest.main()
