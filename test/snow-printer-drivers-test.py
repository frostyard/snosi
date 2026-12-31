#!/usr/bin/env python3
"""Static guard for the Snow and Snowfield printer driver selection."""
from pathlib import Path
import tempfile

REPO = Path(__file__).resolve().parents[1]
SNOW = Path("shared/packages/snow")
DRIVERS = (
    "printer-driver-brlaser",
    "printer-driver-escpr",
    "printer-driver-foo2zjs",
)
HPLIP = (
    "hplip",
    "hplip-data",
    "libhpmud0",
    "libsane-hpaio",
    "printer-driver-hpcups",
)
DISCOVERY = ("cups", "cups-browsed", "cups-daemon", "cups-filters", "ipp-usb")


def package_tokens(text):
    names = set()
    removed = set()
    key = None
    for raw in text.splitlines():
        stripped = raw.strip()
        if not stripped:
            key = None
            continue
        if stripped.startswith("#"):
            continue
        value = None
        if raw[0].isspace():
            if key in ("Packages", "RemovePackages"):
                value = stripped
        elif "=" in stripped:
            name, value = stripped.split("=", 1)
            key = name if name in ("Packages", "RemovePackages") else None
            if not key:
                continue
        else:
            key = None
            continue
        if value is not None:
            line = value.split("#", 1)[0]
            target = names if key == "Packages" else removed
            target.update(line.split())
    return names, removed


def check(root):
    errors = []
    base = root / SNOW
    neutral = base / "mkosi.conf"
    if not neutral.is_file():
        return [f"missing {SNOW}/mkosi.conf"]
    packages, removed = package_tokens(neutral.read_text(encoding="utf-8"))
    for name in DRIVERS:
        if name not in packages:
            errors.append(f"{SNOW}/mkosi.conf does not select {name}")
        if name in removed:
            errors.append(f"{SNOW}/mkosi.conf removes {name}")
    for name in HPLIP:
        if name in packages:
            errors.append(f"{SNOW}/mkosi.conf must not select {name}")
    for name in DISCOVERY:
        if name not in packages:
            errors.append(f"{SNOW}/mkosi.conf lost existing package {name}")
    for suite in ("trixie", "forky"):
        fragment = base / f"{suite}.conf"
        if not fragment.is_file():
            continue
        suite_packages, _ = package_tokens(fragment.read_text(encoding="utf-8"))
        for name in DRIVERS:
            if name in suite_packages:
                errors.append(
                    f"{SNOW}/{suite}.conf duplicates suite-neutral {name}; "
                    "the drivers are available on both suites"
                )
    return errors


def fixture(neutral, trixie="", forky=""):
    tmp = tempfile.TemporaryDirectory()
    root = Path(tmp.name)
    base = root / SNOW
    base.mkdir(parents=True)
    (base / "mkosi.conf").write_text(neutral, encoding="utf-8")
    (base / "trixie.conf").write_text(
        trixie or "[Match]\nRelease=trixie\n\n[Content]\n", encoding="utf-8"
    )
    (base / "forky.conf").write_text(
        forky or "[Match]\nRelease=forky\n\n[Content]\n", encoding="utf-8"
    )
    return tmp, root


def assert_fixture(name, neutral, trixie="", forky="", expected=()):
    tmp, root = fixture(neutral, trixie, forky)
    try:
        errors = check(root)
        if expected:
            text = "\n".join(errors)
            for needle in expected:
                assert needle in text, (name, errors)
        else:
            assert not errors, (name, errors)
    finally:
        tmp.cleanup()


def main():
    errors = check(REPO)
    assert not errors, "snow printer drivers: " + "; ".join(errors)

    good = (
        "[Content]\nPackages="
        + "\n         ".join((*DISCOVERY, *DRIVERS))
        + "\n"
    )
    assert_fixture("good", good)
    assert_fixture(
        "missing driver",
        good.replace("         printer-driver-escpr\n", ""),
        expected=("does not select printer-driver-escpr",),
    )
    assert_fixture(
        "hplip selected",
        good.replace(
            "         printer-driver-foo2zjs\n",
            "         printer-driver-foo2zjs\n         hplip\n",
        ),
        expected=("must not select hplip",),
    )
    assert_fixture(
        "driver moved to a suite fragment",
        good.replace("         printer-driver-brlaser\n", ""),
        forky="[Match]\nRelease=forky\n\n[Content]\nPackages=printer-driver-brlaser\n",
        expected=("duplicates suite-neutral printer-driver-brlaser",),
    )
    assert_fixture(
        "discovery package removed",
        good.replace("         cups-browsed\n", ""),
        expected=("lost existing package cups-browsed",),
    )
    print("PASS: Snow and Snowfield select the brlaser, EPR and foo2zjs drivers on both suites")


if __name__ == "__main__":
    main()
