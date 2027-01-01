#!/usr/bin/python3
"""Check that Forky Snow drops mpris-proxy for GDM greeter accounts."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DROPIN = ROOT / "shared/suite/forky/snow-tree/usr/lib/systemd/user/mpris-proxy.service.d/10-no-gdm-greeter.conf"
SNOW_FRAGMENT = ROOT / "shared/suite/forky/snow.conf"
TRIXIE_TREE = ROOT / "shared/suite/trixie/snow-tree/usr/lib/systemd/user/mpris-proxy.service.d"

assert DROPIN.is_file(), f"missing {DROPIN.relative_to(ROOT)}"
text = DROPIN.read_text()
lines = text.splitlines()
assert lines[0] == "[Unit]", "drop-in must add a user-unit condition"

conditions = [line for line in lines if line.startswith("ConditionUser=")]
assert len(conditions) == 32, "greeter condition must name GDM's base and collision accounts"
assert "ConditionUser=!gdm-greeter" in conditions
assert "ConditionUser=!gnome-initial-setup" in conditions
for suffix in range(2, 17):
    assert f"ConditionUser=!gdm-greeter-{suffix}" in conditions
    assert f"ConditionUser=!gnome-initial-setup-{suffix}" in conditions
assert all("*" not in line for line in conditions), "ConditionUser names must be exact, not globs"
assert all("60578" not in line for line in conditions), "the drop-in must not pin the trial UID"

fragment = SNOW_FRAGMENT.read_text()
assert "[Match]\nRelease=forky" in fragment
assert "ExtraTrees=%D/shared/suite/forky/snow-tree" in fragment
assert not TRIXIE_TREE.exists(), "Trixie must keep the packaged greeter condition"

print("ok - the Forky Snow mpris-proxy drop-in names GDM greeter accounts and stays Forky-only")
