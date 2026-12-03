#!/usr/bin/env python3
"""Offline, shape-only preflight for a disposable secure Snow bootc lab run.

This mirrors the lab lifecycle lane's manifest gate at lab commit
a8b9c332acde69f0a51552af45852c6944d9a2cd, whose normalize() function is
authoritative for the live lane. It does not authenticate artifacts, inspect
registry state, or start a VM.
"""

from datetime import datetime
import io
import json
import re
import sys


MAX_BYTES = 16384
PRODUCT = "snow"
REPO = "ghcr.io/frostyard/snow"
ISO_BASE = "https://repository.frostyard.org/isos/native/v1/"
SNOSI_COMMIT = "39cf19887547f83200866e94e5753888706b49fa"
TRUST_FINGERPRINT = "F37282A35CB6BDFEBFC8FE775A2EAC5C8216FD68"
LIMITS = {
    "iso_boot": 1800,
    "install": 7200,
    "installed_boot": 1800,
    "stage": 3600,
    "reboot": 1800,
}
FIELDS = frozenset({
    "family", "product", "iso_url", "iso_sha256", "iso_version",
    "image_n", "version_n", "version_tag_n",
    "image_n_plus_1", "version_n_plus_1", "version_tag_n_plus_1",
    "target_ref", "snosi_commit", "index_key_sha256", "cosign_key_sha256",
    "mok_cert_sha256", "trust_fingerprint", "secureboot", "encryption",
    "timeouts",
})
FORBIDDEN_FIELDS = frozenset({"recovery_key", "mok_password"})
HEX = r"[0-9a-f]{64}"
DIGEST_REF = re.escape(REPO) + r"@sha256:" + HEX
TAG_REF = re.escape(REPO) + r":[a-z0-9][a-z0-9._-]{0,127}"
VERSION = "%Y%m%d%H%M%S"


class InvalidManifest(Exception):
    def __init__(self, field, reason):
        super().__init__(f"{field}: {reason}")


def unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            # Arbitrary JSON keys could themselves contain sensitive bytes.
            safe_field = key if key in FIELDS | FORBIDDEN_FIELDS else "manifest"
            raise InvalidManifest(safe_field, "duplicate field")
        result[key] = value
    return result


def matches(value, pattern):
    return isinstance(value, str) and re.fullmatch(pattern, value) is not None


def version_valid(value):
    if not matches(value, r"[0-9]{14}"):
        return False
    try:
        return datetime.strptime(value, VERSION).strftime(VERSION) == value
    except ValueError:
        return False


def validate(data):
    if not isinstance(data, dict):
        raise InvalidManifest("manifest", "expected object")
    for field in sorted(data.keys() - FIELDS):
        safe_field = field if field in FORBIDDEN_FIELDS else "manifest"
        raise InvalidManifest(safe_field, "unexpected field")
    for field in sorted(FIELDS - data.keys()):
        raise InvalidManifest(field, "missing field")

    # The family is the product, and this contract is the Snow-only handoff.
    if data["product"] != PRODUCT or not isinstance(data["product"], str):
        raise InvalidManifest("product", "unexpected identity")
    if data["family"] != data["product"] or not isinstance(data["family"], str):
        raise InvalidManifest("family", "expected product name")

    if data["secureboot"] is not True:
        raise InvalidManifest("secureboot", "expected boolean true")
    if data["encryption"] != "tpm2-luks-passphrase":
        raise InvalidManifest("encryption", "expected tpm2-luks-passphrase")

    for field in ("iso_sha256", "index_key_sha256", "cosign_key_sha256",
                  "mok_cert_sha256"):
        if not matches(data[field], HEX):
            raise InvalidManifest(field, "expected lowercase SHA-256 hex")

    if not matches(data["snosi_commit"], r"[0-9a-f]{40}"):
        raise InvalidManifest("snosi_commit", "expected lowercase commit hex")
    if data["snosi_commit"] != SNOSI_COMMIT:
        raise InvalidManifest("snosi_commit", "unexpected pinned commit")
    if data["trust_fingerprint"] != TRUST_FINGERPRINT:
        raise InvalidManifest("trust_fingerprint", "unexpected pinned fingerprint")

    for field in ("iso_version", "version_n", "version_n_plus_1"):
        if not version_valid(data[field]):
            raise InvalidManifest(field, "expected valid UTC timestamp")
    if data["version_n_plus_1"] <= data["version_n"]:
        raise InvalidManifest("version_n_plus_1", "must be later than version_n")

    expected_iso = ISO_BASE + "snosi-installer_" + data["iso_version"] + "_x86-64.iso"
    if data["iso_url"] != expected_iso:
        raise InvalidManifest("iso_url", "expected pinned versioned HTTPS ISO URL")

    for field in ("image_n", "image_n_plus_1"):
        if not matches(data[field], DIGEST_REF):
            raise InvalidManifest(field, "expected immutable Snow digest ref")
    if data["image_n"] == data["image_n_plus_1"]:
        raise InvalidManifest("image_n_plus_1", "must differ from image_n")

    for tag, version in (("version_tag_n", "version_n"),
                         ("version_tag_n_plus_1", "version_n_plus_1")):
        if data[tag] not in (REPO + ":" + data[version],
                             REPO + ":forky-" + data[version]):
            raise InvalidManifest(tag, "expected immutable version tag")

    if not matches(data["target_ref"], TAG_REF):
        raise InvalidManifest("target_ref", "expected tagged Snow ref")
    if data["target_ref"] in (REPO + ":latest", data["version_tag_n"]):
        raise InvalidManifest("target_ref", "must not be latest or N's version tag")

    timeouts = data["timeouts"]
    if not isinstance(timeouts, dict) or set(timeouts) != set(LIMITS):
        raise InvalidManifest("timeouts", "expected the five timeout fields")
    for key, limit in LIMITS.items():
        value = timeouts[key]
        if type(value) is not int or not 300 <= value <= limit:
            raise InvalidManifest("timeouts", f"{key} out of range")


def main(argv):
    if len(argv) != 2:
        raise InvalidManifest("manifest", "expected one file argument")
    try:
        with open(argv[1], "rb") as source:
            content = source.read(MAX_BYTES + 1)
    except OSError:
        raise InvalidManifest("manifest", "cannot read file") from None
    if len(content) > MAX_BYTES:
        raise InvalidManifest("manifest", "file too large")
    try:
        # The input has already been bounded in bytes before json.load parses it.
        data = json.load(io.StringIO(content.decode("utf-8")), object_pairs_hook=unique_pairs)
    except (UnicodeError, json.JSONDecodeError):
        raise InvalidManifest("manifest", "invalid JSON") from None
    validate(data)
    print("manifest: valid")


if __name__ == "__main__":
    try:
        main(sys.argv)
    except InvalidManifest as error:
        print(error, file=sys.stderr)
        sys.exit(1)
