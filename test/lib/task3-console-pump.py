#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Observe the guest VGA console and type one recovery key via QEMU."""
import json
import re
import socket
import subprocess
import sys
import time
from pathlib import Path

# Kernel progress can print between words of the console password prompt, and
# OCR can drop the colon, so the "(press TAB" hint ends the prompt as well.
RECOVERY_PROMPT = re.compile(r"\bPlease\b.{0,160}?\benter passphrase for disk ['\"]?root['\"]?\s*(?::|\(press TAB)")
BOOTED = re.compile(r"Linux version \d|systemd-cryptsetup@root|Please enter passphrase for disk|\blogin:")


class Monitor:
    def __init__(self, stream):
        self.stream = stream
        if "QMP" not in self.read():
            raise RuntimeError("missing QMP greeting")
        self.command("qmp_capabilities")

    def read(self):
        return json.loads(self.stream.readline())

    def command(self, name, **arguments):
        self.stream.write(json.dumps({"execute": name, "arguments": arguments}).encode() + b"\n")
        self.stream.flush()
        while True:
            result = self.read()
            if "event" in result:
                continue
            if "error" in result:
                raise RuntimeError(f"QMP {name} failed: {result['error']['class']}")
            return result["return"]

    def screen(self, path):
        self.command("screendump", filename=str(path))
        result = subprocess.run(
            ["tesseract", str(path), "stdout", "-l", "eng", "--psm", "11"],
            capture_output=True, check=True, text=True, timeout=10,
        )
        return " ".join(result.stdout.split())

    def type_key(self, value):
        for char in value + "\n":
            key = {"-": "minus", "\n": "ret"}.get(char, char)
            self.command("send-key", keys=[{"type": "qcode", "data": key}], **{"hold-time": 40})
            time.sleep(0.08)


def observe(monitor, screen, log, seconds, recovery=None):
    previous_prompt = False
    previous_text = None
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        text = monitor.screen(screen)
        if text != previous_text:
            print(text, file=log, flush=True)
            previous_text = text
        if recovery is None:
            if BOOTED.search(text):
                raise RuntimeError("the guest reached Linux before MOK enrollment")
        else:
            prompt = bool(RECOVERY_PROMPT.search(text))
            if prompt and previous_prompt:
                monitor.type_key(recovery)
                print("[task3: typed recovery passphrase]", file=log, flush=True)
                return
            previous_prompt = prompt
        time.sleep(0.4)
    if recovery is not None:
        raise RuntimeError("the recovery prompt did not appear on the guest display")


def main():
    mode, socket_path, log_path, seconds, *files = sys.argv[1:]
    if mode == "recover" and len(files) == 1:
        recovery = Path(files[0]).read_text()
        if not re.fullmatch(r"[a-z0-9-]+", recovery):
            raise SystemExit("the disposable recovery key uses unsupported keyboard characters")
    elif mode == "observe" and not files:
        recovery = None
    else:
        raise SystemExit("expected an observation or a recovery-key file")
    screen = Path(log_path).with_suffix(".ppm")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(10)
        sock.connect(socket_path)
        with sock.makefile("rwb") as stream, open(log_path, "w") as log:
            observe(Monitor(stream), screen, log, float(seconds), recovery)


if __name__ == "__main__":
    main()
