#!/usr/bin/env python3
"""Offline CLI fixtures for the manual Snow bootc lab manifest preflight.

One optional test compares this validator with the pinned lab gate. Set
SNOSI_LAB_CHECKOUT to a lab checkout and run this file directly from the Snosi
repository root:

    SNOSI_LAB_CHECKOUT=../lab python3 test/bootc-secure-lab-manifest-test.py -k lab_gate -v

The comparison reads the ConfigMap YAML as the immutable blob at LAB_COMMIT
(`git show LAB_COMMIT:path`), never the checkout's worktree file, so an edited
or dirty checkout cannot change what is compared, and a checkout without that
object fails instead of skipping. It extracts qa.py the way the lab's own
operator preflight does and runs only `qa.py validate`, which performs no
network I/O. Cloning the lab once is the only network step; the lane's
`preflight` (trust material, registry) is never run here.
"""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import textwrap
import unittest


VALIDATOR = Path(__file__).with_name("bootc-secure-lab-manifest.py")
SPEC = Path(__file__).resolve().parents[1] / "docs/specs/bootc-secure-lab-handoff.md"
LAB_COMMIT = "a8b9c332acde69f0a51552af45852c6944d9a2cd"
LAB_CHECKOUT = os.environ.get("SNOSI_LAB_CHECKOUT")
LAB_QA_PATTERN = r"(?m)^  qa\.py: \|\n((?:^    .*\n|^\n)*)"
LAB_SCRIPTS = "argo/workflow-templates/snow-bootc-lifecycle-scripts.yaml"
# Spelled out in the spec's recorded comparison; it moves only with VALID.
RECORDED_CANONICAL_SHA256 = (
    "b4483a704b30187b4a0990e8b9764cc97b182a95b738e534a568d4f19aa488c3"
)
RECORDED_RAW_SHA256 = (
    "dd3f908eea2ff5f8621c62194054656e4981187510e87f5d9fc40ea84605c59b"
)


def canonical_form(manifest):
    """The lab's canonical() shape: sorted keys, compact, ASCII, one newline."""
    return (json.dumps(manifest, sort_keys=True, separators=(",", ":"),
                       ensure_ascii=True) + "\n").encode("utf-8")
SNOSI_COMMIT = "39cf19887547f83200866e94e5753888706b49fa"
VALID = {
    "family": "snow",
    "product": "snow",
    "iso_url": "https://repository.frostyard.org/isos/native/v1/snosi-installer_20260924010101_x86-64.iso",
    "iso_sha256": "a" * 64,
    "iso_version": "20260924010101",
    "image_n": "ghcr.io/frostyard/snow@sha256:" + "b" * 64,
    "version_n": "20260924010101",
    "version_tag_n": "ghcr.io/frostyard/snow:20260924010101",
    "image_n_plus_1": "ghcr.io/frostyard/snow@sha256:" + "c" * 64,
    "version_n_plus_1": "20260925010101",
    "version_tag_n_plus_1": "ghcr.io/frostyard/snow:20260925010101",
    "target_ref": "ghcr.io/frostyard/snow:qa-controlled",
    "snosi_commit": SNOSI_COMMIT,
    "index_key_sha256": "e" * 64,
    "cosign_key_sha256": "d" * 64,
    "mok_cert_sha256": "f" * 64,
    "trust_fingerprint": "F37282A35CB6BDFEBFC8FE775A2EAC5C8216FD68",
    "secureboot": True,
    "encryption": "tpm2-luks-passphrase",
    "timeouts": {
        "iso_boot": 1800,
        "install": 7200,
        "installed_boot": 1800,
        "stage": 3600,
        "reboot": 1800,
    },
}


class ManifestCliTest(unittest.TestCase):
    def invoke(self, payload, *, raw=False):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "manifest.json"
            if raw:
                data = payload.encode("utf-8") if isinstance(payload, str) else payload
            else:
                data = json.dumps(payload).encode("utf-8")
            path.write_bytes(data)
            return subprocess.run(
                [sys.executable, str(VALIDATOR), str(path)],
                capture_output=True, text=True, check=False,
            )

    def assert_rejected(self, payload, field, *, raw=False):
        result = self.invoke(payload, raw=raw)
        self.assertNotEqual(result.returncode, 0, field)
        self.assertEqual(result.stdout, "")
        self.assertIn(field, result.stderr)
        self.assertNotIn("ghcr.io/", result.stderr)
        self.assertNotIn("repository.frostyard.org", result.stderr)
        self.assertNotIn("private-credential-sentinel", result.stderr)

    def test_valid_synthetic_manifest_is_accepted(self):
        result = self.invoke(VALID)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "manifest: valid\n")
        self.assertEqual(result.stderr, "")

    def test_forky_version_tags_are_accepted_for_either_side(self):
        for label, tags in (
            ("forky N and N+1", (
                "ghcr.io/frostyard/snow:forky-20260924010101",
                "ghcr.io/frostyard/snow:forky-20260925010101",
            )),
            ("trixie N, forky N+1", (
                VALID["version_tag_n"],
                "ghcr.io/frostyard/snow:forky-20260925010101",
            )),
            ("forky N, trixie N+1", (
                "ghcr.io/frostyard/snow:forky-20260924010101",
                VALID["version_tag_n_plus_1"],
            )),
        ):
            with self.subTest(label=label):
                payload = {**VALID, "version_tag_n": tags[0],
                           "version_tag_n_plus_1": tags[1]}
                result = self.invoke(payload)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, "manifest: valid\n")

    def test_target_ref_may_be_the_immutable_n_plus_1_version_tag(self):
        for target in (VALID["version_tag_n_plus_1"],
                       "ghcr.io/frostyard/snow:forky-20260925010101",
                       "ghcr.io/frostyard/snow:qa-controlled"):
            with self.subTest(target=target):
                result = self.invoke({**VALID, "target_ref": target})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, "manifest: valid\n")

    def test_size_cap_is_the_lab_byte_boundary(self):
        body = json.dumps(VALID).encode("utf-8")
        exact = body + b" " * (16384 - len(body))
        self.assertEqual(len(exact), 16384)
        result = self.invoke(exact, raw=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "manifest: valid\n")

        over = exact + b" "
        self.assertEqual(len(over), 16385)
        result = self.invoke(over, raw=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        # Refused for size, not for the shape of the bytes.
        self.assertEqual(result.stderr, "manifest: file too large\n")
        self.assertNotIn("invalid JSON", result.stderr)

    def test_invalid_calendar_dates_are_refused_even_when_consistent(self):
        # The lab gate checks only the 14-digit shape for these; a date that
        # does not exist is refused here, and never because a tag disagrees.
        for field, value in (
            ("version_n", "20260230010101"),
            ("version_n", "20270229010101"),
            ("version_n_plus_1", "20260431010101"),
            ("iso_version", "20260931010101"),
        ):
            with self.subTest(field=field, value=value):
                payload = {**VALID, field: value}
                if field == "version_n":
                    payload["version_tag_n"] = "ghcr.io/frostyard/snow:" + value
                if field == "version_n_plus_1":
                    payload["version_tag_n_plus_1"] = "ghcr.io/frostyard/snow:" + value
                if field == "iso_version":
                    for key in ("iso_version", "version_n", "version_tag_n"):
                        payload[key] = value
                    payload["iso_url"] = ("https://repository.frostyard.org/isos/native/v1/"
                                          "snosi-installer_" + value + "_x86-64.iso")
                    payload["version_n_plus_1"] = "20261001010101"
                    payload["version_tag_n_plus_1"] = (
                        "ghcr.io/frostyard/snow:20261001010101")
                self.assert_rejected(payload, field)

    def test_optional_lab_probe_manifests_are_outside_this_handoff(self):
        # The lab gate accepts these blocks; the standard Snow handoff does not.
        probes = {
            "sysext_probe": {"features": ["nix"], "units": ["nix-sysext-setup.service"],
                             "first_start": [{"unit": "fixture-first-start.service",
                                               "path": "/etc/snosi-probe/first-start"}]},
            "first_login_probe": {"session_wait": 300, "app_wait": 120},
            "problems_probe": {"path": "fresh"},
            "report_probe": {"intake": "lab"},
        }
        for field, probe in probes.items():
            with self.subTest(probe=field):
                result = self.invoke({**VALID, field: probe})
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertEqual(result.stderr, "manifest: unexpected field\n")

    @unittest.skipUnless(
        LAB_CHECKOUT,
        "set SNOSI_LAB_CHECKOUT to a lab checkout at LAB_COMMIT to compare validators",
    )
    def test_lab_gate_comparison_matches_the_recorded_statuses(self):
        lab = Path(LAB_CHECKOUT)
        # The comparison runs against the immutable blob, never the worktree
        # file: a dirty or locally edited checkout must not change the result.
        blob = subprocess.run(
            ["git", "-C", str(lab), "show", LAB_COMMIT + ":" + LAB_SCRIPTS],
            capture_output=True, check=False,
        )
        self.assertEqual(blob.returncode, 0,
                         "checkout " + str(lab) + " has no " + LAB_COMMIT + ":" + LAB_SCRIPTS
                         + ": " + blob.stderr.decode("utf-8", "replace").strip())
        match = re.search(LAB_QA_PATTERN, blob.stdout.decode("utf-8"))
        self.assertIsNotNone(match, "ConfigMap qa.py payload missing")
        with tempfile.TemporaryDirectory() as temp:
            lab_qa = Path(temp) / "qa.py"
            lab_qa.write_text(textwrap.dedent(match.group(1)), encoding="utf-8")

            def lab_validate(payload):
                path = Path(temp) / "input.json"
                path.write_bytes(payload)
                normalized = Path(temp) / "normalized.json"
                return subprocess.run(
                    [sys.executable, str(lab_qa), "validate", str(path), str(normalized)],
                    capture_output=True, text=True, check=False,
                ), normalized

            body = json.dumps(VALID).encode("utf-8")
            exact = body + b" " * (16384 - len(body))
            forky = {**VALID,
                     "version_tag_n": "ghcr.io/frostyard/snow:forky-20260924010101",
                     "version_tag_n_plus_1": "ghcr.io/frostyard/snow:forky-20260925010101"}
            mixed = {**VALID, "version_tag_n_plus_1": forky["version_tag_n_plus_1"]}
            calendar = {**VALID, "version_n": "20260230010101",
                        "version_tag_n": "ghcr.io/frostyard/snow:20260230010101"}
            probe = {**VALID,
                     "sysext_probe": {"features": ["nix"],
                                      "units": ["nix-sysext-setup.service"],
                                      "first_start": []}}
            # A trixie -> forky sysext suite switch stages N+1 by digest, so the
            # lab accepts a forky N+1 whose version is older than the trixie N.
            switched = {**VALID,
                        "sysext_probe": {"features": ["nix"],
                                         "units": ["nix-sysext-setup.service"],
                                         "first_start": [],
                                         "suite_switch": True},
                        "version_n": VALID["version_n_plus_1"],
                        "version_tag_n": VALID["version_tag_n_plus_1"],
                        "version_n_plus_1": VALID["version_n"],
                        "version_tag_n_plus_1":
                            "ghcr.io/frostyard/snow:forky-" + VALID["version_n"]}
            # The same ordering without a probe must fail in both gates.
            reversed_plain = {**VALID,
                              "version_n": VALID["version_n_plus_1"],
                              "version_tag_n": VALID["version_tag_n_plus_1"],
                              "version_n_plus_1": VALID["version_n"],
                              "version_tag_n_plus_1": VALID["version_tag_n"]}
            cases = (
                # label, bytes, lab accepts, Snosi accepts,
                # lab failure code, exact Snosi failure line
                ("standard", body, True, True, None, None),
                ("forky tags", json.dumps(forky).encode(), True, True, None, None),
                ("trixie N, forky N+1", json.dumps(mixed).encode(), True, True, None, None),
                ("target_ref = N+1 version tag",
                 json.dumps({**VALID, "target_ref": VALID["version_tag_n_plus_1"]}).encode(),
                 True, True, None, None),
                ("exactly 16384 bytes", exact, True, True, None, None),
                ("exactly 16385 bytes", exact + b" ", False, False,
                 "qa_failed:input_size", "manifest: file too large"),
                ("invalid calendar date", json.dumps(calendar).encode(), True, False, None,
                 "version_n: expected valid UTC timestamp"),
                ("probe manifest", json.dumps(probe).encode(), True, False, None,
                 "manifest: unexpected field"),
                ("sysext_probe with a forky N+1 older than the trixie N",
                 json.dumps(switched).encode(), True, False, None,
                 "manifest: unexpected field"),
                ("standard manifest with reverse versions",
                 json.dumps(reversed_plain).encode(), False, False,
                 "qa_failed:version_order",
                 "version_n_plus_1: must be later than version_n"),
            )
            for label, payload, lab_ok, snosi_ok, lab_code, snosi_line in cases:
                with self.subTest(case=label):
                    lab_result, _ = lab_validate(payload)
                    self.assertEqual(lab_result.returncode == 0, lab_ok,
                                     label + ": " + (lab_result.stderr.strip() or "accepted"))
                    snosi_result = self.invoke(payload, raw=True)
                    self.assertEqual(snosi_result.returncode == 0, snosi_ok,
                                     label + ": " + snosi_result.stderr.strip())
                    # Each side keeps its own vocabulary: the lab emits one
                    # fixed code line, Snosi names the field. Neither echoes
                    # manifest text, and neither writes stdout on a rejection.
                    if not lab_ok:
                        self.assertEqual(lab_result.stderr, lab_code + "\n")
                        self.assertEqual(lab_result.stdout, "")
                    if not snosi_ok:
                        self.assertEqual(snosi_result.stderr, snosi_line + "\n")
                        self.assertEqual(snosi_result.stdout, "")
                        self.assertNotIn("ghcr.io/", snosi_result.stderr)
                        self.assertNotIn("https://", snosi_result.stderr)
                    if lab_ok and snosi_ok:
                        self.assertEqual(lab_result.stderr, "")
                        self.assertEqual(snosi_result.stderr, "")

            # The retained hash is the canonical form's, not the raw bytes'.
            lab_result, normalized = lab_validate(body)
            self.assertEqual(lab_result.returncode, 0, lab_result.stderr)
            self.assertEqual(lab_result.stdout.strip(), RECORDED_CANONICAL_SHA256)
            self.assertEqual(hashlib.sha256(body).hexdigest(), RECORDED_RAW_SHA256)
            self.assertEqual(normalized.read_bytes(), canonical_form(VALID))
            self.assertEqual(hashlib.sha256(normalized.read_bytes()).hexdigest(),
                             RECORDED_CANONICAL_SHA256)
            padded, _ = lab_validate(exact)
            self.assertEqual(padded.stdout.strip(), RECORDED_CANONICAL_SHA256)

    def test_missing_and_extra_fields_are_refused(self):
        for field in VALID:
            with self.subTest(missing=field):
                payload = VALID.copy()
                del payload[field]
                self.assert_rejected(payload, field)
        for field in ("unknown", "recovery_key", "mok_password"):
            with self.subTest(extra=field):
                self.assert_rejected({**VALID, field: "private-credential-sentinel"},
                                     "manifest" if field == "unknown" else field)
        self.assert_rejected({**VALID, "private-credential-sentinel": "secret"}, "manifest")

    def test_retired_snosi_only_shape_is_refused(self):
        legacy = {
            "schema": 1,
            "family": "bootc",
            "product": "snow",
            "installer_iso_url": VALID["iso_url"],
            "installer_iso_sha256": VALID["iso_sha256"],
            "image_n": VALID["image_n"],
            "image_n_plus_1": VALID["image_n_plus_1"],
            "version_n": VALID["version_n"],
            "version_n_plus_1": VALID["version_n_plus_1"],
            "target_ref": VALID["target_ref"],
            "cosign_key_sha256": VALID["cosign_key_sha256"],
        }
        self.assert_rejected(legacy, "manifest")

    def test_wrong_identity_and_security_mode_are_refused(self):
        for field, value in (
            ("family", "bootc"), ("family", "floe"),
            ("product", "floe"), ("product", "snow-ab"),
            ("secureboot", False), ("secureboot", 1), ("secureboot", "true"),
            ("encryption", "none"),
        ):
            with self.subTest(field=field, value=value):
                self.assert_rejected({**VALID, field: value}, field)

    def test_iso_url_is_the_pinned_versioned_filename(self):
        for value in (
            "https://repository.frostyard.org/isos/native/v1/snosi-installer-latest-x86-64.iso",
            "http://repository.frostyard.org/isos/native/v1/snosi-installer_20260924010101_x86-64.iso",
            "https://repository.frostyard.org/isos/native/v1/snosi-installer_20260924010101_x86-64.iso?next=latest",
            "https://repository.frostyard.org/isos/native/v1/snosi-installer_20260924010101_x86-64.iso#fragment",
            "https://elsewhere.example/isos/native/v1/snosi-installer_20260924010101_x86-64.iso",
            "https://repository.frostyard.org/isos/native/v1/snosi-installer_20260925010101_x86-64.iso",
            "https://repository.frostyard.org/snosi-installer_20260924010101_x86-64.iso",
        ):
            with self.subTest(url=value):
                self.assert_rejected({**VALID, "iso_url": value}, "iso_url")

    def test_hashes_must_be_lowercase_sha256_hex(self):
        for field in ("iso_sha256", "index_key_sha256", "cosign_key_sha256",
                      "mok_cert_sha256"):
            for value in ("a" * 63, "A" * 64, "g" * 64, 42):
                with self.subTest(field=field, value=value):
                    self.assert_rejected({**VALID, field: value}, field)

    def test_commit_and_trust_pins_are_exact(self):
        for field, value in (
            ("snosi_commit", "0" * 40),
            ("snosi_commit", SNOSI_COMMIT.upper()),
            ("snosi_commit", SNOSI_COMMIT[:-1]),
            ("trust_fingerprint", "0" * 40),
            ("trust_fingerprint", VALID["trust_fingerprint"].lower()),
        ):
            with self.subTest(field=field, value=value):
                self.assert_rejected({**VALID, field: value}, field)

    def test_only_distinct_lowercase_snow_digest_refs_are_accepted(self):
        for field in ("image_n", "image_n_plus_1"):
            for value in (
                "ghcr.io/frostyard/snow:latest",
                "ghcr.io/frostyard/snow-ab@sha256:" + "b" * 64,
                "ghcr.io/elsewhere/snow@sha256:" + "b" * 64,
                "ghcr.io/frostyard/Snow@sha256:" + "b" * 64,
                "ghcr.io/frostyard/snow@sha256:" + "B" * 64,
            ):
                with self.subTest(field=field, value=value):
                    self.assert_rejected({**VALID, field: value}, field)
        self.assert_rejected({**VALID, "image_n_plus_1": VALID["image_n"]}, "image_n_plus_1")

    def test_versions_must_be_distinct_ascending_valid_utc_timestamps(self):
        for field, value in (
            ("iso_version", "20260230010101"),
            ("iso_version", "2026092401010"),
            ("iso_version", 20260924010101),
            ("version_n", "20260230010101"),
            ("version_n", "2026092401010"),
            ("version_n", 20260924010101),
            ("version_n_plus_1", VALID["version_n"]),
            ("version_n_plus_1", "20260923010101"),
        ):
            with self.subTest(field=field, value=value):
                self.assert_rejected({**VALID, field: value}, field)

    def test_version_tags_are_immutable_tag_forms(self):
        for field, version in (("version_tag_n", "version_n"),
                               ("version_tag_n_plus_1", "version_n_plus_1")):
            for value in (
                "ghcr.io/frostyard/snow:latest",
                "ghcr.io/frostyard/snow:" + VALID[version] + "-extra",
                "ghcr.io/frostyard/snow-ab:" + VALID[version],
                "ghcr.io/elsewhere/snow:" + VALID[version],
                "ghcr.io/frostyard/Snow:" + VALID[version],
            ):
                with self.subTest(field=field, value=value):
                    self.assert_rejected({**VALID, field: value}, field)

    def test_target_is_tagged_snow_only(self):
        for value in (
            VALID["image_n"], "ghcr.io/frostyard/snow:",
            "ghcr.io/frostyard/snow:bad tag", "ghcr.io/frostyard/snow:.bad",
            "ghcr.io/frostyard/snow:latest", VALID["version_tag_n"],
            "ghcr.io/frostyard/snow-ab:lab", "ghcr.io/frostyard/Snow:lab",
            "ghcr.io/elsewhere/snow:lab", "ghcr.io/frostyard/snow:" + "x" * 129,
        ):
            with self.subTest(target=value):
                self.assert_rejected({**VALID, "target_ref": value}, "target_ref")

    def test_timeouts_are_bounded_integers(self):
        self.assert_rejected({**VALID, "timeouts": {
            "iso_boot": 1800, "install": 7200, "installed_boot": 1800, "stage": 3600,
        }}, "timeouts")
        self.assert_rejected({**VALID, "timeouts": {
            **VALID["timeouts"], "extra": 300,
        }}, "timeouts")
        for key, value in (
            ("iso_boot", 1801), ("install", 7201), ("installed_boot", 1801),
            ("stage", 3601), ("reboot", 1801), ("iso_boot", 299),
            ("install", True), ("stage", 3600.0), ("reboot", "1800"),
        ):
            with self.subTest(key=key, value=value):
                self.assert_rejected({**VALID, "timeouts": {
                    **VALID["timeouts"], key: value,
                }}, "timeouts")

    def test_malformed_json_duplicate_keys_and_non_object_are_refused(self):
        for text, field in (
            ('{"family": "snow",', "manifest"),
            ('[]', "manifest"),
            (json.dumps(VALID)[:-1] + ', "family": "snow"}', "family"),
            ('{"family": "snow", "family": "snow"}', "family"),
            ('{"private-credential-sentinel": 1, "private-credential-sentinel": 2}', "manifest"),
        ):
            with self.subTest(text=text[:20]):
                self.assert_rejected(text, field, raw=True)

    def test_missing_or_oversized_file_fails_without_echoing_path_or_contents(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "private-credential-sentinel.json"
            result = subprocess.run([sys.executable, str(VALIDATOR), str(path)],
                                    capture_output=True, text=True, check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("private-credential-sentinel", result.stderr)
        result = self.invoke("private-credential-sentinel" + " " * 17000, raw=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("private-credential-sentinel", result.stderr)

    def test_spec_pins_schema_and_lab_evidence(self):
        spec = SPEC.read_text(encoding="utf-8")
        self.assertIn(LAB_COMMIT, spec)
        for field in VALID:
            with self.subTest(field=field):
                self.assertIn(f"`{field}`", spec)
        rules = " ".join(spec.split("## Rules", 1)[1].split("## Derived artifacts", 1)[0].split())
        for requirement in (
            r"ISO at `iso_url`.*verify its bytes against `iso_sha256`",
            r"`image_n` and `image_n_plus_1` with Cosign.*committed key",
            r"`target_ref`.*`image_n_plus_1`.*before.*after.*stage",
            r"`qa\.py validate`.*before VM creation",
            r"SHA-256 of\s+the lab's canonical form.*not the SHA-256 of the submitted",
            r"\.status\.staged\.image\.imageDigest.*N\+1",
            r"fresh-boot `.status.booted.image.imageDigest` equality to N\+1",
            r"`bootc rollback`.*reboot to N.*\.status\.booted\.image\.imageDigest.*`image_n`",
            r"BLOCKED/unproven",
        ):
            with self.subTest(requirement=requirement):
                self.assertRegex(rules, re.compile(requirement, re.IGNORECASE))

    def test_spec_records_both_validators_and_their_differences(self):
        spec = " ".join(SPEC.read_text(encoding="utf-8").split())
        for statement in (
            r"`manifest-sha256\.txt`.*`manifest_sha256`.*`preflight\.json`",
            r"two independent computations of the same expression",
            r"first gate on the manifest.*not\s*the first step of the workflow",
            r"read from the pinned source.*not a row the validate-only comparison",
            r"immutable blob at `LAB_COMMIT`",
            r"fails the test\s*instead of skipping",
            r"hash of the raw input bytes is \*\*not\*\* retained",
            r"`not_canonical`",
            r"`snow-bootc-lifecycle-scripts`.*read-only at `/opt/snow-qa`",
            r"`datetime\.strptime",
            r"20260230010101",
            r"`sysext_probe`, `first_login_probe`, `problems_probe`, `report_probe`",
            r"16384",
            r"16385",
            r"immutable N\+1 version tag as `target_ref`",
            r"`forky-<version>` tag form",
            r"SNOSI_LAB_CHECKOUT",
        ):
            with self.subTest(statement=statement):
                self.assertRegex(spec, re.compile(statement, re.IGNORECASE))


if __name__ == "__main__":
    unittest.main()
