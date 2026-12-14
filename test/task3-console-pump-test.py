#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Regression tests for Task 3's VGA observation and QMP keyboard."""
import importlib.util
import io
import json
import unittest
from pathlib import Path
from unittest.mock import patch

PUMP = Path(__file__).resolve().parent / "lib/task3-console-pump.py"
spec = importlib.util.spec_from_file_location("task3_pump", PUMP)
pump = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pump)


class ScreenSequence:
    def __init__(self, frames):
        self.frames = iter(frames)
        self.keys = []

    def screen(self, _):
        return next(self.frames)

    def type_key(self, key):
        self.keys.append(key)


class ConsoleTest(unittest.TestCase):
    def observe(self, monitor, recovery, timestamps=(0, 0, 1, 2, 3, 4)):
        log = io.StringIO()
        with (
            patch.object(pump.time, "sleep"),
            patch.object(pump.time, "monotonic", side_effect=timestamps),
        ):
            pump.observe(monitor, None, log, seconds=3, recovery=recovery)
        return log.getvalue()

    def test_recovery_requires_stable_root_prompt(self):
        prompt = "Please enter passphrase for disk 'root': (press TAB for no echo)"
        monitor = ScreenSequence([prompt, "Boot menu", prompt, prompt])
        log = self.observe(monitor, "fixture-recovery", timestamps=(0, 0, 1, 2, 2.5))
        self.assertEqual(monitor.keys, ["fixture-recovery"])
        self.assertEqual(log.count("[task3: typed recovery passphrase]"), 1)
        self.assertNotIn("fixture-recovery", log)

    def test_kernel_progress_can_interrupt_the_prompt(self):
        prompt = (
            "Please [10.999098] ata4: SATA link down (SStatus 0 SControl 300) "
            "enter passphrase for disk root: (press TAB for no echo)"
        )
        monitor = ScreenSequence([prompt, prompt])
        self.observe(monitor, "fixture-recovery")
        self.assertEqual(monitor.keys, ["fixture-recovery"])

    def test_prompt_with_a_colon_lost_by_ocr(self):
        prompt = (
            "Please 5.201909] ata1: SATA link down (SStatus 0 SControl 300) "
            "enter passphrase for disk root (press TAB for no echo)"
        )
        monitor = ScreenSequence([prompt, prompt])
        self.observe(monitor, "fixture-recovery")
        self.assertEqual(monitor.keys, ["fixture-recovery"])

    def test_other_disks_and_generic_prompts_do_not_get_the_key(self):
        monitor = ScreenSequence([
            "Please enter passphrase for disk home:",
            "Please enter passphrase for disk rootfs (press TAB for no echo)",
            "Password:",
        ])
        with self.assertRaisesRegex(RuntimeError, "did not appear"):
            self.observe(monitor, "fixture-recovery")
        self.assertEqual(monitor.keys, [])

    def test_pre_enrollment_probe_rejects_a_guest_reaching_the_prompt(self):
        monitor = ScreenSequence(["UEFI menu", "Please enter passphrase for disk root:"])
        with self.assertRaisesRegex(RuntimeError, "before MOK enrollment"):
            self.observe(monitor, None)
        self.assertEqual(monitor.keys, [])

    def test_pre_enrollment_probe_rejects_a_garbled_prompt(self):
        for prompt in (
            "enter passphrase for disk root (press TAB for no echo)",
            "Please [5.201909] ata1: SATA link down enter passphrase for disk root:",
        ):
            monitor = ScreenSequence([prompt])
            with self.assertRaisesRegex(RuntimeError, "before MOK enrollment"):
                self.observe(monitor, None)

    def test_qmp_event_does_not_consume_command_reply_and_key_mapping(self):
        stream = unittest.mock.Mock()
        stream.readline.side_effect = [
            b'{"QMP": {}}', b'{"return": {}}',
            b'{"event": "RESET"}', b'{"return": {}}', b'{"return": {}}',
        ]
        monitor = pump.Monitor(stream)
        with patch.object(pump.time, "sleep"):
            monitor.type_key("-")
        messages = [json.loads(call.args[0]) for call in stream.write.call_args_list]
        self.assertEqual([message["execute"] for message in messages],
                         ["qmp_capabilities", "send-key", "send-key"])
        self.assertEqual([message["arguments"]["keys"][0]["data"] for message in messages[1:]],
                         ["minus", "ret"])
        for message in messages[1:]:
            self.assertEqual(set(message["arguments"]), {"keys", "hold-time"})


if __name__ == "__main__":
    unittest.main()
