#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Exercise the production APT policy and pre-publication guard offline."""
import hashlib
import os
from pathlib import Path
import pwd
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
KERNEL = ROOT / "shared/kernel/backports"
PREF = KERNEL / "sandbox/etc/apt/preferences.d/forky"
BLOCKED_KERNELS = [f"7.2.{patch}" for patch in range(11, 16)] + [f"7.3.{patch}" for patch in range(3, 8)]


def run(*args, **kwargs):
    return subprocess.run(args, text=True, capture_output=True, **kwargs)


def package(name, version, extra=""):
    return f"Package: {name}\nArchitecture: amd64\nVersion: {version}\nFilename: pool/{name}.deb\nSize: 1\nSHA256: {'0' * 64}\n{extra}\n\n"


def kernel(upstream, suffix, abi):
    version = upstream + suffix
    image = f"linux-image-{upstream}{abi}-amd64"
    modules = f"linux-modules-{upstream}{abi}-amd64"
    return (
        package("linux-image-amd64", version, f"Depends: {image} (= {version})")
        + package(image, version, f"Depends: {modules} (= {version}), dracut\nPre-Depends: linux-base (>= 4.17~)")
        + package(modules, version)
    )


def test_apt(tmp, backports_version, forky_version, expected):
    suites = {
        "trixie": ("Debian", package("dracut", "106-6") + package("linux-base", "4.12.1")),
        "trixie-backports": (
            "Debian Backports",
            kernel(backports_version, "-1~bpo13+1", "+deb13")
            + "".join(kernel(v, "-1~bpo13+1", "+deb13") for v in BLOCKED_KERNELS)
            + package("linux-base", "4.17~bpo13+1"),
        ),
        "forky": (
            "Debian",
            kernel(forky_version, "-1", "+deb14")
            + "".join(kernel(v, "-1", "+deb14") for v in BLOCKED_KERNELS)
            + package("linux-base", "4.17") + package("dracut", "113-7")
            + package("linux-headers-amd64", "7.3.12-1"),
        ),
    }
    for suite, (origin, packages) in suites.items():
        dist = tmp / "dists" / suite
        index = dist / "main/binary-amd64/Packages"
        index.parent.mkdir(parents=True)
        index.write_text(packages)
        digest = hashlib.sha256(index.read_bytes()).hexdigest()
        (dist / "Release").write_text(
            f"Origin: {origin}\nCodename: {suite}\nSuite: {suite}\n"
            f"SHA256:\n {digest} {index.stat().st_size} main/binary-amd64/Packages\n"
        )
    sources = tmp / "sources.list"
    sources.write_text("".join(f"deb [trusted=yes] {tmp.as_uri()} {suite} main\n" for suite in suites))
    # APT reads APT_CONFIG before the system fragments. Do not inherit the
    # runner's acquisition, cache or hook settings for this local fixture.
    config = tmp / "apt.conf"
    config.write_text('Dir::Etc::parts "/dev/null";\nDir::Etc::main "/dev/null";\n')
    env = dict(os.environ, APT_CONFIG=str(config), LC_ALL="C")
    (tmp / "lists/partial").mkdir(parents=True)
    opts = [
        "-o", "APT::Architecture=amd64", "-o", "APT::Architectures=amd64",
        "-o", f"APT::Sandbox::User={pwd.getpwuid(os.getuid()).pw_name}",
        "-o", "Acquire::Languages=none", "-o", "Dir::Etc::sourceparts=/dev/null",
        "-o", f"Dir::Etc::sourcelist={sources}", "-o", f"Dir::Etc::preferences={PREF}",
        "-o", "Dir::Etc::preferencesparts=/dev/null", "-o", "Dir::State::status=/dev/null",
        "-o", f"Dir::State::lists={tmp / 'lists'}", "-o", f"Dir::Cache={tmp}",
    ]

    def apt(command, *args):
        return run(command, *opts, *args, env=env)

    update = apt("apt-get", "--error-on=any", "update")
    assert update.returncode == 0, update.stdout + update.stderr
    solve = apt("apt-get", "-s", "--no-install-recommends", "install", "linux-image-amd64")
    assert solve.returncode == 0, update.stdout + update.stderr + solve.stdout + solve.stderr
    assert f"Inst linux-image-amd64 ({expected} " in solve.stdout, solve.stdout
    assert "Inst linux-base (4.17~bpo13+1 " in solve.stdout, solve.stdout
    assert "Inst dracut (106-6 " in solve.stdout, solve.stdout
    solve = apt("apt-get", "-s", "install", "linux-headers-amd64")
    assert solve.returncode != 0, solve.stdout
    policy = apt("apt-cache", "policy", "linux-image-amd64")
    assert policy.returncode == 0, policy.stderr
    for suffix, abi in (("-1~bpo13+1", "+deb13"), ("-1", "+deb14")):
        for version in BLOCKED_KERNELS:
            assert f"{version}{suffix} -1" in policy.stdout, policy.stdout
            solve = apt("apt-get", "-s", "install", f"linux-image-{version}{abi}-amd64")
            assert solve.returncode != 0, solve.stdout
    print(f"ok - APT chose {expected} and kept ancillary packages out of Forky")


def test_guard(tmp):
    guard = tmp / "check-published-kernel.sh"
    shutil.copyfile(KERNEL / guard.name, guard)
    # No network, mounts or image execution. The guard reads actual dpkg
    # status files; only the transport to the published root is stubbed.
    podman = tmp / "podman"
    podman.write_text("""#!/bin/bash
set -eu
case "$*" in
    'pull --policy always --quiet ghcr.io/frostyard/snow:latest')
        [[ ${FAIL_PULL:-0} == 0 ]] && echo fixture-id ;;
    'image mount fixture-id') echo "$PUBLISHED_ROOT" ;;
    'image unmount fixture-id' | 'image rm ghcr.io/frostyard/snow:latest') ;;
    *) exit 99 ;;
esac
""")
    podman.chmod(0o755)
    env = dict(os.environ, PATH=f"{tmp}:{os.environ['PATH']}", PUBLISHED_ROOT=str(tmp / "published"))
    approved = tmp / "allowed-downgrades"
    approved.write_text("# no approval\n")

    def status(root, abi, version):
        db = tmp / root / "usr/lib/sysimage/dpkg"
        db.mkdir(parents=True, exist_ok=True)
        (db / "status").write_text(
            f"Package: linux-image-{abi}-amd64\nArchitecture: amd64\nVersion: {version}\n"
            "Status: install ok installed\nMaintainer: Fixture <test@example.org>\nDescription: Fixture\n\n"
        )

    status("published", "7.3.11+deb14", "7.3.11-1")
    for abi, version, expected in (
        ("7.3.11+deb14", "7.3.11-1", True),
        ("7.3.12+deb13", "7.3.12-1~bpo13+1", True),
        ("7.3.8+deb13", "7.3.8-1~bpo13+1", False),
    ):
        status("candidate", abi, version)
        result = run("bash", str(guard), "ghcr.io/frostyard/snow", str(tmp / "candidate"), env=env)
        assert (result.returncode == 0) == expected, result.stdout + result.stderr
    assert "the Debian kernel would downgrade from 7.3.11-1 in :latest to 7.3.8-1~bpo13+1" in result.stderr
    approved.write_text("snow 7.3.11-1 7.3.8-1~bpo13+1\n")
    args = ("bash", str(guard), "ghcr.io/frostyard/snow", str(tmp / "candidate"))
    assert run(*args, env=env).returncode == 0
    assert run(*args, env=dict(env, FAIL_PULL="1")).returncode != 0
    status("published", "7.3.12+deb14", "7.3.12-1")
    assert run(*args, env=env).returncode != 0
    (tmp / "published/usr/lib/sysimage/dpkg/status").unlink()
    assert run(*args, env=env).returncode != 0
    print("ok - publication guard passes equal/newer, rejects a downgrade, allows only an exact exception, and fails closed")


with tempfile.TemporaryDirectory() as directory:
    tmp = Path(directory)
    test_apt(tmp / "backports-wins", "7.3.12", "7.3.11", "7.3.12-1~bpo13+1")
    test_apt(tmp / "forky-wins", "7.3.11", "7.3.12", "7.3.12-1")
    test_guard(tmp)
