#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Validate authored feature copy and generate the base image's offline catalogue."""

import argparse
import json
import re
import sys
import tomllib
from pathlib import Path
from urllib.parse import urlsplit

BASE_TREE = Path("mkosi.images/base/mkosi.extra")
CATALOG = Path("usr/share/snosi/feature-catalog.json")
TEXT_FIELDS = {"name", "summary", "description"}
LINK_FIELDS = {"documentation", "project", "license"}
FEATURE_ID = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*")
HOST_LABEL = r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
DNS_NAME = re.compile(rf"(?:{HOST_LABEL}\.)+{HOST_LABEL}", re.ASCII | re.IGNORECASE)


def feature_ids(root):
    """Read vendor definitions, not .feature.d overrides or .transfer files."""
    found = {}
    for directory in ("usr/lib", "usr/local/lib", "etc"):
        for path in sorted((root / directory).glob("sysupdate*.d/*.feature")):
            feature = path.stem
            if (
                not FEATURE_ID.fullmatch(feature)
                or path.parent.relative_to(root) != Path(f"usr/lib/sysupdate.{feature}.d")
                or not path.is_file()
                or path.is_symlink()
            ):
                raise ValueError(f"{path}: expected usr/lib/sysupdate.<id>.d/<id>.feature")
            found[feature] = path
    if not found:
        raise ValueError(f"{root}: no sysupdate feature definitions found")
    return found


def https_url(value):
    if (
        not isinstance(value, str)
        or not value.startswith("https://")
        or not value.isascii()
        or not value.isprintable()
        or re.search(r"[\s<>\"\\]|%(?![0-9a-fA-F]{2})", value)
    ):
        return False
    try:
        parsed = urlsplit(value)
        return (
            parsed.hostname is not None
            and DNS_NAME.fullmatch(parsed.hostname) is not None
            and "@" not in parsed.netloc
            and not parsed.netloc.endswith(":")
            and parsed.port != 0
        )
    except ValueError:  # Invalid authority, port or IPv6 brackets.
        return False


def read_copy(path):
    try:
        if path.is_symlink():
            raise ValueError("expected a regular TOML file, not a symlink")
        with path.open("rb") as stream:
            data = tomllib.load(stream)
        if data.keys() != TEXT_FIELDS | {"programs", "links"}:
            raise ValueError("expected exactly name, summary, description, programs and links")
        for field in sorted(TEXT_FIELDS):
            value = data[field]
            if not isinstance(value, str) or not value.strip() or not value.isprintable():
                raise ValueError(f"{field} must be nonblank, single-line plain text")
        programs = data["programs"]
        if (
            not isinstance(programs, list)
            or not programs
            or any(not isinstance(name, str) or not name.strip() or not name.isprintable() for name in programs)
        ):
            raise ValueError("programs must be a nonempty list of nonblank, single-line plain-text names")
        links = data["links"]
        if (
            not isinstance(links, dict)
            or links.keys() - LINK_FIELDS
            or not links.keys() & {"project", "documentation"}
        ):
            raise ValueError("links needs project or documentation, with optional license")
        for label, value in links.items():
            if not https_url(value):
                raise ValueError(f"links.{label} must be an absolute HTTPS URL without credentials")
        return data
    except (OSError, ValueError) as error:
        raise ValueError(f"{path}: {error}") from error


def authored_catalog(repo):
    features = feature_ids(repo / BASE_TREE)
    recipes = repo / "mkosi.images"
    for path in sorted(recipes.glob("*/feature.toml")):
        if path.parent.name not in features:
            raise ValueError(f"{path}: orphan metadata (no base .feature)")

    catalog = {}
    for feature, definition in sorted(features.items()):
        recipe = recipes / feature / "mkosi.conf"
        path = recipe.with_name("feature.toml")
        if not recipe.is_file():
            raise ValueError(f"{definition}: no extension recipe {recipe}")
        if not path.is_file():
            raise ValueError(f"{definition}: missing metadata {path}")
        catalog[feature] = read_copy(path)
    return catalog


def install_catalog(catalog, root):
    shipped = feature_ids(root)
    missing = shipped.keys() - catalog.keys()
    if missing:
        raise ValueError(f"{root}: missing catalogue metadata for {', '.join(sorted(missing))}")
    # The base finalizer runs after RemoveFiles=; don't offer features removed
    # for this suite. Product and user filtering remain the consumer's job.
    data = {"schema_version": 1, "features": {feature: catalog[feature] for feature in shipped}}
    path = root / CATALOG
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, sort_keys=True, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    path.chmod(0o644)
    return len(shipped)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--install-root", type=Path, help="write the catalogue to this mkosi build root")
    args = parser.parse_args()
    try:
        catalog = authored_catalog(args.repo)
        if args.install_root is not None:
            count = install_catalog(catalog, args.install_root)
            print(f"Installed {CATALOG} ({count} features)")
        else:
            print(f"Validated metadata for {len(catalog)} features")
    except (OSError, ValueError) as error:
        parser.exit(1, f"feature catalogue: {error}\n")


if __name__ == "__main__":
    sys.exit(main())
