#!/usr/bin/env python3
"""Pin the shared Snow tmpfiles rule to private directories, not credential files."""
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
filename = "gnome-remote-desktop-state.conf"
rule = root / "shared/snow/tree/usr/lib/tmpfiles.d" / filename
account = "gnome-remote-desktop"
state = f"/var/lib/{account}/.local"
paths = [state, f"{state}/share", f"{state}/share/{account}"]
expected = [["d", path, "0700", account, account, "-"] for path in paths]
actual = [line.split() for line in rule.read_text().splitlines()
          if line.strip() and not line.lstrip().startswith("#")]
assert actual == expected, (rule, actual, expected)

# mkosi runs tmpfiles before the audit, which inventories only empty directories.
outcome_map = root / "shared/composition/snow/var-outcomes.txt"
outcomes = outcome_map.read_text().splitlines()
assert f"{paths[-1].removeprefix('/var/')}\ttmpfiles" in outcomes, outcome_map
assert f"lib/{account}\tdiscard" not in outcomes, outcome_map
# Resolve the service account in the test root to the runner's IDs. This
# executes the installed rule without needing chown privileges or host accounts.
with tempfile.TemporaryDirectory(prefix="grd-state-") as tmp:
    image = Path(tmp)
    (image / "etc").mkdir()
    (image / "etc/passwd").write_text(
        f"{account}:x:{os.getuid()}:{os.getgid()}::/var/lib/{account}:/usr/sbin/nologin\n"
    )
    (image / "etc/group").write_text(f"{account}:x:{os.getgid()}:\n")
    rules = image / "usr/lib/tmpfiles.d"
    rules.mkdir(parents=True)
    shutil.copyfile(rule, rules / filename)
    create = ["systemd-tmpfiles", f"--root={image}", "--create", filename]
    subprocess.run(create, check=True)
    directories = [image / path.removeprefix("/") for path in paths]
    credentials = directories[-1] / "credentials.ini"
    assert not credentials.exists(), credentials
    credentials.write_bytes(b"throwaway contents\n")
    for directory in directories:
        directory.chmod(0o755)
    subprocess.run(create, check=True)
    for directory in directories:
        assert stat.S_IMODE(directory.stat().st_mode) == 0o700, directory
    assert credentials.read_bytes() == b"throwaway contents\n", credentials

print("PASS: Snow creates three private Remote Desktop directories without touching their contents")
