#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Stage a verified, unpacked google-chrome-stable tree under usr/.

usage: stage.py SOURCE DEST

Local-only and unprivileged. Never runs package code. See README.md.
"""
import os
import shutil
import stat
import sys
import tempfile

CHROME_REL = ("opt", "google", "chrome")
LIB_REL = ("usr", "lib", "google-chrome")
DESKTOPS = ("google-chrome.desktop", "com.google.Chrome.desktop")
SIZES = (16, 24, 32, 48, 64, 128, 256)
SANDBOX = "chrome-sandbox"
SETUID_MODE = 0o4755


class StageError(Exception):
    pass


def lstat(path):
    try:
        return os.lstat(path)
    except OSError as e:
        raise StageError(f"missing required input: {path}: {e.strerror}")


def require_dir(path):
    if not stat.S_ISDIR(lstat(path).st_mode):
        raise StageError(f"not a real directory (symlinks are not followed): {path}")


def require_file(path):
    st = lstat(path)
    if not stat.S_ISREG(st.st_mode):
        raise StageError(f"not a regular file (symlinks are not followed): {path}")
    return st


def plan_tree(src_dir):
    """Return (dirs, files) relative lists for the selected payload."""
    dirs, files = [], []
    cron = os.path.join(src_dir, "cron")
    if os.path.lexists(cron) and not stat.S_ISDIR(os.lstat(cron).st_mode):
        raise StageError("cron must be a real directory when present: cron")

    def fail(e):
        raise StageError(f"cannot read payload: {e.filename}: {e.strerror}")

    for root, dnames, fnames in os.walk(src_dir, followlinks=False, onerror=fail):
        rel_root = os.path.relpath(root, src_dir)
        if rel_root == ".":
            rel_root = ""
            # only the real top-level cron/ directory (checked above) is
            # excluded wholesale and never inspected
            if "cron" in dnames:
                dnames.remove("cron")
        dnames.sort()
        for n in dnames:
            rel = os.path.join(rel_root, n)
            st = lstat(os.path.join(src_dir, rel))
            if not stat.S_ISDIR(st.st_mode):
                raise StageError(f"symlink or special entry in payload: {rel}")
            dirs.append(rel)
        for n in sorted(fnames):
            rel = os.path.join(rel_root, n)
            st = lstat(os.path.join(src_dir, rel))
            if not stat.S_ISREG(st.st_mode):
                raise StageError(f"symlink or special entry in payload: {rel}")
            if st.st_mode & 0o7000 and not (rel == SANDBOX and st.st_mode & 0o7777 == SETUID_MODE):
                raise StageError(f"unexpected setuid/setgid/sticky bit: {rel}")
            files.append(rel)
    return dirs, files


def validate(source):
    if os.path.islink(source) or not os.path.isdir(source):
        raise StageError(f"SOURCE is not a directory: {source}")
    p = source
    for part in CHROME_REL:
        p = os.path.join(p, part)
        require_dir(p)
    chrome = p
    for name in ("chrome", "google-chrome"):
        st = require_file(os.path.join(chrome, name))
        if not st.st_mode & 0o111:
            raise StageError(f"not executable: {name}")
    st = require_file(os.path.join(chrome, SANDBOX))
    if st.st_mode & 0o7777 != SETUID_MODE:
        raise StageError(f"{SANDBOX} must have mode 04755, found {st.st_mode & 0o7777:04o}")
    for s in SIZES:
        require_file(os.path.join(chrome, f"product_logo_{s}.png"))
    apps = source
    for part in ("usr", "share", "applications"):
        apps = os.path.join(apps, part)
        require_dir(apps)
    desktops = []
    for d in DESKTOPS:
        st = require_file(os.path.join(apps, d))
        if st.st_mode & 0o7000:
            raise StageError(f"unexpected special mode bits: {d}")
        desktops.append(os.path.join(apps, d))
    dirs, files = plan_tree(chrome)
    return chrome, dirs, files, desktops


def copy_file(src, dst):
    mode = os.lstat(src).st_mode & 0o7777
    with open(src, "rb") as i, open(dst, "xb") as o:
        shutil.copyfileobj(i, o)
    os.chmod(dst, mode)


def build(tmp, chrome, dirs, files, desktops):
    lib = os.path.join(tmp, *LIB_REL)
    os.makedirs(lib)
    for rel in dirs:
        os.mkdir(os.path.join(lib, rel))
    for rel in files:
        copy_file(os.path.join(chrome, rel), os.path.join(lib, rel))
    # a directory is only world-searchable if we say so, whatever the umask
    for root, _, _ in os.walk(os.path.join(tmp, "usr")):
        os.chmod(root, 0o755)

    bindir = os.path.join(tmp, "usr", "bin")
    os.makedirs(bindir)
    for name in ("google-chrome-stable", "google-chrome"):
        os.symlink("../lib/google-chrome/google-chrome", os.path.join(bindir, name))

    appdir = os.path.join(tmp, "usr", "share", "applications")
    os.makedirs(appdir)
    for d in desktops:
        copy_file(d, os.path.join(appdir, os.path.basename(d)))

    for s in SIZES:
        d = os.path.join(tmp, "usr", "share", "icons", "hicolor", f"{s}x{s}", "apps")
        os.makedirs(d)
        os.symlink(f"../../../../../lib/google-chrome/product_logo_{s}.png",
                   os.path.join(d, "google-chrome.png"))
    for root, _, _ in os.walk(os.path.join(tmp, "usr")):
        os.chmod(root, 0o755)


def main(argv):
    if len(argv) != 3:
        print("usage: stage.py SOURCE DEST", file=sys.stderr)
        return 2
    source, dest = argv[1], argv[2]
    tmp = None
    try:
        if os.path.lexists(dest):
            raise StageError(f"DEST already exists: {dest}")
        parent = os.path.dirname(os.path.abspath(dest))
        if not os.path.isdir(parent):
            raise StageError(f"DEST parent is not a directory: {parent}")
        real_src = os.path.realpath(source)
        real_dst = os.path.join(os.path.realpath(parent), os.path.basename(dest))
        if real_dst == real_src or real_dst.startswith(real_src + os.sep) \
                or real_src.startswith(real_dst + os.sep):
            raise StageError("SOURCE and DEST must be disjoint")
        chrome, dirs, files, desktops = validate(source)
        tmp = tempfile.mkdtemp(prefix=".chrome-stage-", dir=parent)
        build(tmp, chrome, dirs, files, desktops)
        os.chmod(tmp, 0o755)
        if os.path.lexists(dest):
            raise StageError(f"DEST already exists: {dest}")
        os.rename(tmp, dest)
        tmp = None
        return 0
    except (StageError, OSError) as e:
        print(f"stage.py: error: {e}", file=sys.stderr)
        return 1
    finally:
        if tmp is not None:
            shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
