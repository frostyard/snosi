#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Run the documented Firn download, verification and write commands on fixtures."""

from hashlib import sha256
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from textwrap import dedent
import unittest


ROOT = Path(__file__).resolve().parent.parent
GUIDE = ROOT / "docs" / "installing.md"
ISO = "snosi-installer.iso"
OK = f"{ISO}: OK"
# Only these two external programs are needed. Run every operation that could
# use the network or touch a device through a stub; no sudo or dd is available.
STUBS = r'''
awk_bin=$(type -P awk) || exit 125
sum_bin=$(type -P sha256sum) || exit 125
PATH=$PWD
awk() { "$awk_bin" "$@"; }
sha256sum() { "$sum_bin" "$@"; }
curl() { [[ $FIRN_CASE != download-fails ]]; }
gpg() {
    local fingerprint=F37282A35CB6BDFEBFC8FE775A2EAC5C8216FD68
    if [[ $FIRN_CASE == wrong-fingerprint ]]; then
        fingerprint=0000000000000000000000000000000000000000
    fi
    printf 'pub:::::::::\nfpr:::::::::%s:\nsub:::::::::\nfpr:::::::::1111111111111111111111111111111111111111:\n' "$fingerprint"
    if [[ $FIRN_CASE == extra-primary-key ]]; then
        printf 'pub:::::::::\nfpr:::::::::2222222222222222222222222222222222222222:\n'
    fi
}
gpgv() {
    printf 'signature checked\n'
    [[ $FIRN_CASE != bad-signature ]]
}
test() {
    if [[ $1 == -b ]]; then
        [[ $2 == "$FIRN_DEVICE" && $FIRN_CASE != missing-device ]]
    else
        builtin test "$@"
    fi
}
lsblk() {
    if [[ $1 == -dn ]]; then
        if [[ $FIRN_CASE == partition ]]; then printf 'part\n'; else printf 'disk\n'; fi
    else
        [[ $FIRN_CASE != inspection-fails ]] || return 1
        printf 'disk inspected\n'
    fi
}
sudo() {
    printf 'mock write\n'
    [[ $1 == dd && $2 == if=snosi-installer.iso && $3 == "of=$FIRN_DEVICE" && $FIRN_CASE != dd-fails ]]
}
sync() { printf 'mock sync\n'; }
'''


def blocks_in(heading: str) -> list[str]:
    text = GUIDE.read_text(encoding="utf-8")
    section = text.split(f"\n## {heading}\n", 1)[1].split("\n## ", 1)[0]
    return [dedent(match[2]) for match in re.finditer(r"^([ ]*)```bash\n(.*?)^\1```$", section, re.M | re.S)]


def write_block() -> str:
    (block,) = [block for block in blocks_in("Write and boot the installer") if "sudo dd" in block]
    return block


def run(block: str, case: str, reply: str = "") -> tuple[int, str]:
    with TemporaryDirectory(prefix="snosi-docs-firn-") as directory:
        root = Path(directory)
        device = root / "not-a-device"
        payload = b"fake installer bytes\n"
        digest = sha256(payload).hexdigest()
        if case != "missing-iso":
            (root / ISO).write_bytes(b"different bytes\n" if case == "wrong-checksum" else payload)
        (root / "SHA256SUMS").write_text(f"{digest}  snosi-installer_20261228000000_x86-64.iso\n")
        (root / "reply").write_text(f"{device if reply == 'exact' else reply}\n")
        # Substitute a fake device path and a file for the tty, without
        # changing the read, comparison, or write conditions in the block.
        block = re.sub(r"^(\s*DISK=)\S+", r'\1"$FIRN_DEVICE"', block, flags=re.M)
        block = block.replace("</dev/tty", '<"$FIRN_REPLY"')
        result = subprocess.run(
            ["bash", "--noprofile", "--norc", "-s"], input=STUBS + block, cwd=root,
            env={"PATH": os.environ["PATH"], "LC_ALL": "C", "FIRN_CASE": case,
                 "FIRN_DEVICE": str(device), "FIRN_REPLY": str(root / "reply")},
            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=5,
        )
        if result.returncode == 125:
            raise RuntimeError("Firn fixtures require awk and sha256sum")
        return result.returncode, result.stdout


class FirnInstallTest(unittest.TestCase):
    def test_verify(self):
        block = "\n".join(blocks_in("Download and verify Firn"))
        status, output = run(block, "good")
        self.assertEqual(status, 0, output)
        self.assertIn(f"signature checked\n{OK}\n", output)
        for case in ("download-fails", "wrong-fingerprint", "extra-primary-key",
                     "bad-signature", "wrong-checksum"):
            with self.subTest(case=case):
                status, output = run(block, case)
                self.assertNotIn(OK, output)
                self.assertNotEqual(status, 0, output)
                if case in ("download-fails", "wrong-fingerprint", "extra-primary-key"):
                    self.assertNotIn("signature checked", output)

    def test_write_uses_a_placeholder(self):
        defaults = re.findall(r"^[ \t]*DISK=(\S+)", write_block(), re.M)
        self.assertEqual(defaults, ["/dev/REPLACE-ME"])

    def test_write(self):
        block = write_block()
        with self.subTest(case="confirm"):
            status, output = run(block, "confirm", "exact")
            self.assertEqual(status, 0, output)
            self.assertRegex(output, r"disk inspected\n[^\n]*to cancel: mock write\nmock sync\n")
        with self.subTest(case="dd-fails"):
            status, output = run(block, "dd-fails", "exact")
            self.assertNotEqual(status, 0, output)
            self.assertIn("mock write", output)
            self.assertNotIn("mock sync", output)
        for case, reply in (("blank", ""), ("wrong-reply", "/dev/other"), ("missing-iso", "exact"),
                            ("missing-device", "exact"), ("partition", "exact"), ("inspection-fails", "exact")):
            with self.subTest(case=case):
                status, output = run(block, case, reply)
                self.assertNotIn("mock write", output)
                self.assertNotEqual(status, 0, output)


if __name__ == "__main__":
    unittest.main()
