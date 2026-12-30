#!/usr/bin/python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Run one Cage at a time. Keep Firn's restart state only in memory."""
import ctypes
import os
import re
import resource
import socket
import subprocess
import sys
import tempfile

MAX_STATE = 1024 * 1024


class Names(ctypes.Structure):
    _fields_ = [(key, ctypes.c_char_p) for key in
                ("rules", "model", "layout", "variant", "options")]


def keymap(spec):
    if not re.fullmatch(rb"[a-zA-Z0-9_-]+(?::[a-zA-Z0-9_-]+|:[a-zA-Z0-9_-]*:[a-zA-Z0-9_-]+)?", spec):
        return None
    layout, variant, model = (spec.split(b":") + [b"", b""])[:3]
    if layout == b"custom":
        return None
    return Names(b"evdev", model or b"pc105", layout, variant, b"")


def compiles(names):
    """Use the same library and rules as Cage, without printing diagnostics."""
    if names is None:
        return False
    try:
        lib = ctypes.CDLL("libxkbcommon.so.0")
    except OSError:
        return False
    pointer = ctypes.c_void_p
    lib.xkb_context_new.restype = pointer
    lib.xkb_context_unref.argtypes = [pointer]
    lib.xkb_context_set_log_level.argtypes = [pointer, ctypes.c_int]
    lib.xkb_keymap_new_from_names.argtypes = [pointer, ctypes.POINTER(Names), ctypes.c_int]
    lib.xkb_keymap_new_from_names.restype = pointer
    lib.xkb_keymap_unref.argtypes = [pointer]
    context = lib.xkb_context_new(0)
    if not context:
        return False
    try:
        lib.xkb_context_set_log_level(context, 10)  # critical only
        mapping = lib.xkb_keymap_new_from_names(context, ctypes.byref(names), 0)
        if not mapping:
            return False
        lib.xkb_keymap_unref(mapping)
        return True
    finally:
        lib.xkb_context_unref(context)


def serve(command, listener, env):
    layout, state, fallback = b"us", b"", False
    while True:
        names = keymap(layout)
        cage_env = dict(env, XKB_DEFAULT_RULES=names.rules.decode(),
                        XKB_DEFAULT_MODEL=names.model.decode(),
                        XKB_DEFAULT_LAYOUT=names.layout.decode(),
                        XKB_DEFAULT_VARIANT=names.variant.decode(), XKB_DEFAULT_OPTIONS="")
        next_session = None
        restored = False
        # Keep the foreground VT, but don't reuse display, speech or audio
        # sockets from the last generation. The speech client reaps its
        # helpers before it exits, and dbus-run-session closes the bus.
        with tempfile.TemporaryDirectory(prefix="cage-", dir=env["XDG_RUNTIME_DIR"]) as runtime:
            cage_env["XDG_RUNTIME_DIR"] = runtime
            with subprocess.Popen(command, env=cage_env) as cage:
                while cage.poll() is None:
                    try:
                        conn, _ = listener.accept()
                    except TimeoutError:
                        continue
                    with conn:
                        conn.settimeout(2)
                        try:
                            with conn.makefile("rb") as request:
                                header = request.readline(256)
                                if header == b"restore\n" and not restored:
                                    mode = b"fallback-us" if fallback else layout
                                    conn.sendall(mode + b"\n" + state)
                                    restored = True
                                    continue
                                if header == b"ready\n" and restored:
                                    conn.sendall(b"ok")
                                    state = b""  # the resumed window opened
                                    continue
                                op, _, spec = header.rstrip(b"\n").partition(b" ")
                                if op == b"check" and compiles(keymap(spec)):
                                    conn.sendall(b"ok")
                                    continue
                                if (op == b"switch" and restored and not state
                                        and next_session is None and compiles(keymap(spec))):
                                    data = request.read(MAX_STATE + 1)
                                    if 0 < len(data) <= MAX_STATE:
                                        conn.sendall(b"ok")
                                        next_session = spec, data
                                        del data
                                        continue
                                conn.sendall(b"no")
                        except OSError:
                            # A disconnected client cannot request a restart.
                            continue
        if state and layout != b"us":
            # Cage (or its client) exited before the non-US window was
            # ready. Retry exactly once with US and the same RAM snapshot.
            # The new Firn warns and clears passwords before taking input.
            layout, fallback = b"us", True
            continue
        if next_session is None or cage.returncode != 0:
            return cage.returncode if cage.returncode >= 0 else 128 - cage.returncode
        layout, state = next_session
        fallback = False


def main(command):
    # The subprocesses inherit this limit; a restart must not write even
    # a diagnostic core file containing the wizard's inputs.
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    env = dict(os.environ)
    # A filesystem address inside a private directory, not a state file.
    # Only processes with the kiosk's UID can connect; only the endpoint
    # address and public XKB IDs enter the environment.
    with tempfile.TemporaryDirectory(prefix="kb-", dir=env["XDG_RUNTIME_DIR"]) as directory:
        with socket.socket(socket.AF_UNIX) as listener:
            env["FIRN_KEYBOARD_SOCKET_V1"] = directory + "/session"
            listener.bind(env["FIRN_KEYBOARD_SOCKET_V1"])
            listener.listen(1)
            listener.settimeout(0.2)
            return serve(command, listener, env)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
