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
assert lines[1] == "# GDM greeters and initial setup share Debian-gdm, but ordinary users do not.", "drop-in comment must explain the group guard"
conditions = [line for line in lines if line.startswith("ConditionGroup=")]
assert conditions == ["ConditionGroup=!Debian-gdm"], "drop-in must exclude the GDM dynamic-account primary group"
assert not any(line.startswith("ConditionUser=") for line in lines), "the drop-in must not pin account names or UIDs"

fragment = SNOW_FRAGMENT.read_text()
assert "[Match]\nRelease=forky" in fragment
assert "ExtraTrees=%D/shared/suite/forky/snow-tree" in fragment
assert not TRIXIE_TREE.exists(), "Trixie must keep the packaged greeter condition"

print("ok - the Forky Snow mpris-proxy drop-in excludes the Debian-gdm group and stays Forky-only")
