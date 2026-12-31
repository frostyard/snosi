#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
TREE = Path("mkosi.images/base/mkosi.extra")
DEST = Path("usr/share/snosi/feature-catalog.json")
HOOK = REPO / "mkosi.images/base/feature-catalog.finalize"
CLI = [sys.executable, str(REPO / "scripts/feature-catalog.py")]
COPY = '''name = "Test feature"
summary = "A short line"
description = "An example description."
programs = ["Example tool", "Example viewer"]

[links]
documentation = "https://example.org/guide/"
'''


def make_feature(root, name):
    path = root / f"usr/lib/sysupdate.{name}.d/{name}.feature"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("[Feature]\nEnabled=false\n", encoding="utf-8")
    return path


class CatalogueTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.recipe = self.root / "mkosi.images/example/mkosi.conf"
        self.recipe.parent.mkdir(parents=True)
        self.recipe.touch()
        self.meta = self.recipe.with_name("feature.toml")
        self.meta.write_text(COPY, encoding="utf-8")
        make_feature(self.root / TREE, "example")

    def run_check(self, *args):
        return subprocess.run(CLI + ["--repo", str(self.root), *args], capture_output=True, text=True)

    def expect_failure(self, message):
        result = self.run_check()
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(message, result.stderr)

    def test_live_sources(self):
        subprocess.run(CLI, check=True)
        base = (REPO / "mkosi.images/base/mkosi.conf").read_text(encoding="utf-8")
        self.assertIn(f"FinalizeScripts=%D/{HOOK.relative_to(REPO)}", base.splitlines())
        # Require every tracked sysupdate definition to live in the source tree
        # the static check scans. This also catches definitions added by a profile.
        tracked = subprocess.check_output(
            ["git", "ls-files", "-z", "--", "*.feature"], cwd=REPO, text=True,
        ).split("\0")
        self.assertTrue(tracked[0])
        for file in filter(None, tracked):
            path = Path(file)
            self.assertEqual(path.parent, TREE / "usr/lib" / f"sysupdate.{path.stem}.d")

    def test_missing_metadata(self):
        self.meta.unlink()
        self.expect_failure("missing metadata")

    def test_missing_recipe(self):
        self.recipe.unlink()
        self.expect_failure("no extension recipe")

    def test_orphan_metadata(self):
        make_feature(self.root / TREE, "other")
        next((self.root / TREE).rglob("example.feature")).unlink()
        self.expect_failure("orphan metadata")

    def test_duplicate_definition(self):
        other = self.root / TREE / "etc/sysupdate.example.d/example.feature"
        other.parent.mkdir(parents=True)
        other.touch()
        self.expect_failure("expected usr/lib/sysupdate.<id>.d/<id>.feature")

    def test_invalid_metadata(self):
        for bad in (
            COPY.replace('name = "Test feature"', 'name = " "'),
            COPY.replace('summary = "A short line"', 'summary = 9'),
            COPY.replace('description = "An example description."\n', ''),
            COPY.replace("[links]", 'id = "example"\n\n[links]'),
            COPY.replace("[links]", 'name = "Duplicate name"\n\n[links]'),
            COPY.replace("documentation =", "license ="),
            COPY + 'download = "https://example.org/not-copy"\n',
            COPY.replace('"An example description."', r'"Invalid\nline break"'),
        ):
            with self.subTest(toml=bad):
                self.meta.write_text(bad, encoding="utf-8")
                self.expect_failure("feature.toml:")

    def test_missing_programs(self):
        self.meta.write_text(COPY.replace('programs = ["Example tool", "Example viewer"]\n', ''), encoding="utf-8")
        self.expect_failure("expected exactly name, summary, description, programs and links")

    def test_invalid_programs(self):
        for value in ('"A tool"', '[]', '["A tool", 7]', '["A tool", "  "]', r'["Line\nbreak"]'):
            with self.subTest(value=value):
                self.meta.write_text(COPY.replace('["Example tool", "Example viewer"]', value), encoding="utf-8")
                self.expect_failure("programs must be a nonempty list of nonblank, single-line plain-text names")

    def test_invalid_links(self):
        for url in (
            "", "javascript:alert(1)", "http://example.org", "https:///guide",
            "https://user:secret@example.org/", "https://example.org:99999/",
            "https://example.org:abc/", "https://example.org:0/", "https://example.org:/",
            "https://example.org/bad space", "https://example.org/%q0", "https://-bad.example.org",
            "https://bad..example.org/", r"https://foo\n.example.org/",
        ):
            with self.subTest(url=url):
                self.meta.write_text(COPY.replace("https://example.org/guide/", url), encoding="utf-8")
                self.expect_failure("links.documentation must be an absolute HTTPS URL")

    def test_install_rejects_unknown_shipped_feature(self):
        built = self.root / "built"
        make_feature(built, "example")
        make_feature(built, "unexpected")
        result = self.run_check("--install-root", str(built))
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("missing catalogue metadata for unexpected", result.stderr)
        self.assertFalse((built / DEST).exists())

    def test_base_hook(self):
        # Stage the vendor definitions as the base finalizer sees them. A real
        # mkosi base build applies RemoveFiles= before invoking this hook.
        for removed in (set(), {"himmelblau", "sunshine"}):
            with self.subTest(removed=removed), tempfile.TemporaryDirectory() as tmp:
                built = Path(tmp)
                shipped = built / "usr/lib"
                shutil.copytree(REPO / TREE / "usr/lib", shipped, ignore=shutil.ignore_patterns(
                    *(f"sysupdate.{name}.d" for name in removed),
                ))
                env = dict(os.environ, SRCDIR=str(REPO), BUILDROOT=str(built))
                before = {path.relative_to(built): path.read_bytes()
                          for path in shipped.glob("sysupdate.*.d/*") if path.is_file()}
                subprocess.run([str(HOOK)], env=env, check=True)
                output = built / DEST
                generated = output.read_bytes()
                self.assertEqual(stat.S_IMODE(output.stat().st_mode), 0o644)
                data = json.loads(generated)
                self.assertEqual(data["schema_version"], 1)
                self.assertEqual(data["features"].keys(), {path.stem for path in before if path.suffix == ".feature"})
                self.assertFalse(data["features"].keys() & removed)
                self.assertIn(
                    "Free for noncommercial use; commercial use requires a separate paid licence.",
                    data["features"]["openbot"]["description"],
                )
                self.assertEqual(data["features"]["docker"]["programs"],
                                 ["Docker Engine", "Docker Compose", "Docker Buildx"])
                self.assertEqual(data["features"]["docker"]["links"]["documentation"],
                                 "https://frostyard.org/docs/sysexts/docker/")
                self.assertTrue(all((built / path).read_bytes() == content for path, content in before.items()))
                subprocess.run([str(HOOK)], env=env, check=True)
                self.assertEqual(output.read_bytes(), generated)


if __name__ == "__main__":
    unittest.main()
