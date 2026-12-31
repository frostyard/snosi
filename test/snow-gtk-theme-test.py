#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Static guard for the Snow GTK theme (docs/adr/0034-snow-gtk-theme.md).

Snow and Snowfield ship the Snow theme from shared/snow/tree:
  usr/share/themes/Snow/{index.theme,gtk-3.0,gtk-4.0,libadwaita}
and select it in zz0-01-snowlinux-desktop.gschema.override.

This test checks that:
  1. test/fixtures/frostyard-design/colors.css is the byte copy of
     frostyard/core's design tokens at the pinned commit;
  2. every colour the theme writes is one of those tokens (an alpha may
     change, the colour may not);
  3. the libadwaita import target is inert on trixie; on forky, every rule
     is scoped to dark style at normal contrast and leaves the accent alone;
  4. only forky seeds the one-line import in new accounts;
  5. the gschema override names the shipped theme and a font the image
     installs;
  6. GTK 3 flat buttons stay transparent in backdrop and disabled states;
  7. the day/night wallpaper (usr/share/backgrounds/snow/snow-{l,d}.svg)
     is the current output of artwork/wallpaper/generate_snow_wallpaper.py,
     paints only design-token colours, and is the pair that snow.xml and
     the gschema override name;
  8. GTK 4 applications without libadwaita follow the light style
     (docs/adr/0049-switch-the-gtk-theme-with-the-desktop-style.md): on
     trixie through Snow-light and snow-gtk-style.service, whose program runs
     here against a stand-in for GSettings; on forky through GTK itself.
Checks 2 and 7 also run on bad fixtures, and check 6's resolver runs on a
fixture with the old backdrop rule, so the guard is shown to fail.

No root, no network, no GTK, no image build.
"""

import hashlib
import importlib.machinery
import importlib.util
import os
import re
import signal
import subprocess
import sys
import tempfile
import types
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
TREE = REPO / "shared/snow/tree"
THEME = TREE / "usr/share/themes/Snow"
SUITES = REPO / "shared/suite"
TRIXIE = SUITES / "trixie/snow-tree"
FORKY = SUITES / "forky/snow-tree"
LIGHT = TRIXIE / "usr/share/themes/Snow-light"
STYLE = TRIXIE / "usr/libexec/snow-gtk-style"
STYLE_UNIT = TRIXIE / "usr/lib/systemd/user/snow-gtk-style.service"
STYLE_DB = "service-db:shm/snow_gtk_style"
STYLE_OBJECT = "/ca/desrt/dconf/shm/snow_gtk_style"  # the same database on the bus
STYLE_KEY = "/org/gnome/desktop/interface/gtk-theme"
USER_PRESETS = TREE / "usr/lib/systemd/user-preset"
LIBADWAITA = Path("usr/share/themes/Snow/libadwaita/gtk.css")
SKEL = Path("etc/skel/.config/gtk-4.0/gtk.css")
DARK_NORMAL = "@media (prefers-color-scheme: dark) and (prefers-contrast: no-preference)"
OVERRIDE = TREE / "usr/share/glib-2.0/schemas/zz0-01-snowlinux-desktop.gschema.override"
COMPOSITION = REPO / "shared/composition/snow/mkosi.conf"
PACKAGES = REPO / "shared/packages/snow/mkosi.conf"
TOKENS = REPO / "test/fixtures/frostyard-design/colors.css"
WALLPAPER = {"day": "/usr/share/backgrounds/snow/snow-l.svg",
             "night": "/usr/share/backgrounds/snow/snow-d.svg"}
WALLPAPER_XML = TREE / "usr/share/gnome-background-properties/snow.xml"
WALLPAPER_GENERATOR = REPO / "artwork/wallpaper/generate_snow_wallpaper.py"

# Byte copy of frostyard/core .agents/skills/frostyard-design/tokens/colors.css
# at its last change, core commit 67fc054 (unchanged at core main 8dc26fa,
# 2026-11-09). A change to the copy must change this pin.
CORE_COMMIT = "67fc05436bb7b58be1781ed1a55bef765607da7f"
TOKENS_SHA256 = "7c3026520376af0091b7d05f5213499e458cd6befcce118d39235e3de520e624"

GTK3_BASE = 'resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained-dark.css'
GTK4_BASE = 'resource:///org/gtk/libgtk/theme/Default/Default-dark.css'
GTK4_LIGHT = 'resource:///org/gtk/libgtk/theme/Default/Default-light.css'
GTK4_BOTH = 'resource:///org/gtk/libgtk/theme/Default/gtk.css'
# The interface font family -> the package that ships it.
FONT_PACKAGES = {"Inter Variable": "fonts-inter-variable"}

PASS = 0
FAIL = 0


def check(description, ok, detail=""):
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f"ok - {description}")
    else:
        FAIL += 1
        print(f"not ok - {description}{': ' + detail if detail else ''}", file=sys.stderr)


def strip_comments(css):
    return re.sub(r"/\*.*?\*/", "", css, flags=re.S)


def hex_rgb(value):
    value = value.lstrip("#")
    if len(value) in (3, 4):
        value = "".join(c * 2 for c in value[:3])
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


HEX = re.compile(r"#([0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3,4})\b")
RGB = re.compile(r"\brgba?\(\s*(\d+)[\s,]+(\d+)[\s,]+(\d+)", re.I)


def colours(css):
    """Every (r, g, b) a stylesheet writes, with the text that wrote it."""
    css = strip_comments(css)
    found = [(hex_rgb(m.group(1)), m.group(0)) for m in HEX.finditer(css)]
    found += [((int(m.group(1)), int(m.group(2)), int(m.group(3))), m.group(0))
              for m in RGB.finditer(css)]
    return found


def token_palette(css):
    return {rgb for rgb, _ in colours(css)}


def off_palette(css, palette):
    return sorted({text for rgb, text in colours(css) if rgb not in palette})


SVG_PAINT = re.compile(r'\b(fill|stroke|stop-color|flood-color|lighting-color|color)="([^"]*)"')
SVG_NOT_A_COLOUR = re.compile(r"^(none|currentColor|url\(#[^)]+\))$")


def svg_off_palette(svg, palette):
    """Paint values in an SVG that are not design tokens; a named colour
    such as white counts as off-palette."""
    bad = set()
    for _, value in SVG_PAINT.findall(svg):
        if SVG_NOT_A_COLOUR.match(value):
            continue
        found = colours(value)
        if not found or any(rgb not in palette for rgb, _ in found):
            bad.add(value)
    return sorted(bad)


def split_selectors(text):
    """Split on commas outside parentheses."""
    start = depth = 0
    for i, char in enumerate(text):
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
        elif char == "," and depth == 0:
            yield text[start:i].strip()
            start = i + 1
    yield text[start:].strip()


def compound(selector):
    """Parse only element/class/pseudo compounds and simple :not arguments."""
    if re.search(r"\s|[>+~]", selector):
        return None
    element = re.match(r"[a-zA-Z_][\w-]*|\*", selector)
    name = element.group() if element else None
    rest = selector[element.end():] if element else selector
    classes, pseudos, negations = set(), set(), []
    count = 0
    while rest:
        token = re.match(r":not\(([.:])([\w-]+)\)|([.:])([\w-]+)", rest)
        if not token:
            return None
        if token.group(1):
            negations.append((token.group(1), token.group(2)))
        else:
            target = classes if token.group(3) == "." else pseudos
            target.add(token.group(4))
        count += 1
        rest = rest[token.end():]
    return name, classes, pseudos, negations, (0, count, int(name not in (None, "*")))


def resolve(css, element, classes, pseudos, prop):
    """Resolve one property in Snow's local GTK 3 compound-selector rules.

    Imports are not expanded; combinators and unsupported syntax are ignored.
    """
    body = re.sub(r"@(import|define-color)\b[^;]*;", "", strip_comments(css))
    winner, value = None, None
    for order, rule in enumerate(re.finditer(r"([^{}]+)\{([^{}]*)\}", body)):
        declarations = {}
        for declaration in rule.group(2).split(";"):
            key, sep, val = declaration.partition(":")
            if sep:
                declarations[key.strip()] = val.strip()
        if prop not in declarations:
            continue
        for selector in split_selectors(rule.group(1)):
            parsed = compound(selector)
            if parsed is None:
                continue
            name, required_classes, required_pseudos, negations, specificity = parsed
            if name not in (None, "*", element):
                continue
            if not required_classes <= classes or not required_pseudos <= pseudos:
                continue
            if any(arg in (classes if kind == "." else pseudos)
                   for kind, arg in negations):
                continue
            rank = (specificity, order)
            if winner is None or rank >= winner:
                winner, value = rank, declarations[prop]
    return value


def check_flat_buttons(css):
    """Check 6, also callable against the old CSS for a regression test."""
    states = [({"flat"}, set())]
    for classes, pseudos_list in [
        ({"flat"}, [{"backdrop"}, {"backdrop", "disabled"}, {"disabled"}]),
        ({"titlebutton"}, [{"backdrop"}, {"backdrop", "disabled"}, {"disabled"}]),
        ({"sidebar-button"}, [{"backdrop"}, {"backdrop", "disabled"}, {"disabled"}]),
        ({"suggested-action", "flat"}, [{"backdrop"}, {"backdrop", "disabled"}, {"disabled"}]),
        ({"destructive-action", "flat"}, [{"backdrop"}, {"backdrop", "disabled"}, {"disabled"}]),
    ]:
        states.extend((classes, pseudos) for pseudos in pseudos_list)
    for classes, pseudos in states:
        label = ".".join(["button"] + sorted(classes))
        label += "".join(":" + p for p in sorted(pseudos))
        check(f"GTK 3 {label} has no background image",
              resolve(css, "button", classes, pseudos, "background-image") == "none")
        if pseudos:
            check(f"GTK 3 {label} has a transparent border",
                  resolve(css, "button", classes, pseudos, "border-color") == "transparent")
    check(f"GTK 3 flat-button transparency covers {len(states)} widget states", len(states) == 16)
    plain = resolve(css, "button", set(), {"backdrop"}, "background-image")
    check("a plain GTK 3 backdrop button retains its fill", plain not in (None, "none"))
    buggy = ("button:backdrop, button:backdrop.flat { background-image: image(@snow_panel_bright); }"
             "button.flat { background-image: none; }")
    check("the resolver detects the old flat backdrop fill",
          resolve(buggy, "button", {"flat"}, {"backdrop"}, "background-image")
          == "image(@snow_panel_bright)")
    fixture = ("button.flat { color: first; } button { color: later; }"
               "button.flat { border-color: first; } .flat { border-color: less-specific; }"
               "button.flat { border-color: last; }")
    check("cascade specificity beats source order",
          resolve(fixture, "button", {"flat"}, set(), "color") == "first")
    check("cascade source order breaks a specificity tie",
          resolve(fixture, "button", {"flat"}, set(), "border-color") == "last")


def load_style():
    """snow-gtk-style as a module; it imports gi only when it runs."""
    sys.dont_write_bytecode = True  # keep __pycache__ out of the image tree
    loader = importlib.machinery.SourceFileLoader("snow_gtk_style", str(STYLE))
    module = importlib.util.module_from_spec(
        importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


def run_style(style, home, scheme, *steps):
    """Run the style program's main() against a stand-in for GSettings.

    Each step is a color-scheme to switch to, "lock" or "unlock" for an
    administrator's lock on gtk-theme, or a signal to send. Returns the volatile
    gtk-theme after the start and after each step, then what the program left
    behind, and the (object, key) pairs it wrote. The settings are read-only
    here: a write can only go to dconf's service.
    """
    volatile, handlers, signals, seen, wrote = {}, {}, {}, [], set()
    state = {"scheme": scheme, "locked": False, "running": True}
    if steps[0] == "locked":
        state["locked"], steps = True, steps[1:]
    profile = "/the/session's/own/profile"

    def notify(signal_name):
        for handler in handlers.get(signal_name, []):
            handler(None, signal_name.partition("::")[2])

    class Settings:
        @staticmethod
        def new(schema):
            assert schema == "org.gnome.desktop.interface", schema
            # dconf reads the profile when GSettings starts. Another one than
            # the session's can hold another style, or name another database.
            assert os.environ.get("DCONF_PROFILE") == profile, "not the session's dconf profile"
            return Settings()

        def get_string(self, key):
            return {"color-scheme": state["scheme"]}[key]

        def is_writable(self, key):
            return {"gtk-theme": not state["locked"]}[key]

        def connect(self, name, handler):
            handlers.setdefault(name, []).append(handler)

    class Variant:
        def __init__(self, kind, value):
            self.kind, self.value = kind, value

        def get_data_as_bytes(self):
            return types.SimpleNamespace(get_data=lambda: self)

    class Bus:
        def call_sync(self, name, path, interface, method, parameters, *_):
            assert (name, interface, method) == (
                "ca.desrt.dconf", "ca.desrt.dconf.Writer", "Change"), (name, interface, method)
            change, = parameters.value
            assert (parameters.kind, change.kind) == ("(ay)", "a{smv}")
            for key, value in change.value.items():
                wrote.add((path, key))
                volatile[key] = None if value is None else value.value

    class MainLoop:
        def quit(self, *_):
            state["running"] = False

        def run(self):
            seen.append(volatile.get(STYLE_KEY))
            for step in steps:
                if isinstance(step, signal.Signals):
                    signals[step]()
                elif step in ("lock", "unlock"):
                    state["locked"] = step == "lock"
                    notify("writable-changed::gtk-theme")
                else:
                    state["scheme"] = step
                    notify("changed::color-scheme")
                seen.append(volatile.get(STYLE_KEY))
            assert not state["running"], "the program ignored its stop signal"

    glib = types.SimpleNamespace(
        MainLoop=MainLoop, Variant=Variant, PRIORITY_DEFAULT=0,
        unix_signal_add=lambda _priority, number, handler: signals.update({number: handler}),
        get_user_data_dir=lambda: f"{home}/.local/share", get_home_dir=lambda: str(home),
        get_system_data_dirs=lambda: ["/usr/share"])
    repository = types.ModuleType("gi.repository")
    repository.GLib = glib
    repository.Gio = types.SimpleNamespace(
        Settings=Settings, BusType=types.SimpleNamespace(SESSION="session"),
        DBusCallFlags=types.SimpleNamespace(NONE=0),
        bus_get_sync=lambda kind, _: {"session": Bus()}[kind])
    fakes = {"gi": types.ModuleType("gi"), "gi.repository": repository}
    saved = {name: sys.modules.get(name) for name in fakes}
    environ = dict(os.environ)
    os.environ["DCONF_PROFILE"] = profile
    sys.modules.update(fakes)
    try:
        style.main()
    finally:
        os.environ.clear()
        os.environ.update(environ)
        for name, module in saved.items():
            if module is None:
                del sys.modules[name]
            else:
                sys.modules[name] = module
    return seen, volatile.get(STYLE_KEY), wrote


def check_style_program(style):
    """What the style program does, start to stop."""
    with tempfile.TemporaryDirectory() as tmp:
        home = Path(tmp)
        for name, scheme, steps, expected in [
            ("starts light, stops", "default", [], ["Snow-light"]),
            ("starts with prefer-light", "prefer-light", [], ["Snow-light"]),
            ("starts dark", "prefer-dark", [], [None]),
            ("follows dark to light and back", "prefer-dark",
             ["default", "prefer-dark"], [None, "Snow-light", None]),
            ("follows light to dark and back", "default",
             ["prefer-dark", "prefer-light"], ["Snow-light", None, "Snow-light"]),
            ("leaves a locked theme alone", "default",
             ["locked", "prefer-dark", "default"], [None, None, None]),
            ("follows a lock that comes and goes", "default",
             ["lock", "unlock"], ["Snow-light", None, "Snow-light"]),
        ]:
            for stop in (signal.SIGTERM, signal.SIGINT):
                try:
                    seen, left, wrote = run_style(style, home, scheme, *steps, stop)
                except (AssertionError, AttributeError, KeyError) as error:
                    check(f"the style program {name} ({stop.name})", False, repr(error))
                    continue
                check(f"the style program {name} ({stop.name}): gtk-theme {expected}",
                      seen[:-1] == expected, str(seen))
                check(f"... then clears its setting ({stop.name})", left is None, str(left))
                check(f"... and writes only the theme in its own database ({stop.name})",
                      wrote == {(STYLE_OBJECT, STYLE_KEY)}, str(wrote))
        (home / ".themes/Snow").mkdir(parents=True)
        try:
            seen, _, _ = run_style(style, home, "default", signal.SIGTERM)
        except (AssertionError, AttributeError, KeyError) as error:
            seen = [repr(error)]
        check("the style program keeps a user's own theme named Snow", seen[0] is None, str(seen))


def databases(path):
    """The database lines of a dconf profile, in order."""
    lines = path.read_text().splitlines() if path.is_file() else []
    return [line.strip() for line in lines if line.strip() and not line.startswith("#")]


def check_light_style():
    """Check 8."""
    def imports(sheet):
        return strip_comments(sheet.read_text()).strip() if sheet.is_file() else "missing"

    check("forky's Snow GTK 4 theme is GTK's own, which follows the style",
          imports(FORKY / "usr/share/themes/Snow/gtk-4.0/gtk.css")
          == f'@import url("{GTK4_BOTH}");')
    for tree in (TREE, FORKY):
        stray = [str(path.relative_to(REPO)) for path in tree.rglob("*")
                 if path.name.startswith(("Snow-light", "snow-gtk-style"))]
        check(f"{tree.relative_to(REPO)} ships no part of trixie's style service", not stray,
              ", ".join(stray))

    check("Snow-light's GTK 4 theme is GTK's light built-in theme",
          imports(LIGHT / "gtk-4.0/gtk.css") == f'@import url("{GTK4_LIGHT}");')
    check("Snow-light keeps GTK's dark theme for applications that ask for it",
          imports(LIGHT / "gtk-4.0/gtk-dark.css") == f'@import url("{GTK4_BASE}");')
    for rel in ("gtk-3.0/gtk.css", "gtk-3.0/gtk-dark.css"):
        check(f"Snow-light's {rel} is Snow's GTK 3 theme",
              imports(LIGHT / rel) == '@import url("../../Snow/gtk-3.0/gtk.css");')
    index = LIGHT / "index.theme"
    check("Snow-light's index.theme names GtkTheme=Snow-light",
          index.is_file() and "\nGtkTheme=Snow-light\n" in index.read_text())

    # The user's choice wins because of the order of the databases.
    shared = databases(TREE / "etc/dconf/profile/user")
    check("the user profile reads the style database after every other",
          shared[:1] == ["user-db:user"]
          and databases(TRIXIE / "etc/dconf/profile/user") == shared + [STYLE_DB])

    unit = STYLE_UNIT.read_text() if STYLE_UNIT.is_file() else ""
    after = " ".join(re.findall(r"^After=(.*)$", unit, re.M)).split()
    check("the style service runs the shipped program",
          "\nExecStart=/usr/libexec/snow-gtk-style\n" in unit)
    check("the style service starts and stops with the graphical session",
          "\nWantedBy=graphical-session.target\n" in unit
          and "\nPartOf=graphical-session.target\n" in unit)
    check("the style service stops before the bus and dconf do",
          {"dbus.service", "dconf.service"} <= set(after), str(after))
    check("no Snow user preset disables the style service",
          not any(re.search(r"^\s*disable\s+(snow-|\*)", preset.read_text(), re.M)
                  for preset in USER_PRESETS.glob("*.preset")))
    fragment = SUITES / "trixie/snow.conf"
    check("shared/suite/trixie/snow.conf adds the style tree",
          fragment.is_file()
          and "ExtraTrees=%D/shared/suite/trixie/snow-tree" in fragment.read_text().splitlines())
    packages = (REPO / "shared/packages/snow/mkosi.conf").read_text()
    check("both suites ship the Python GI binding needed on trixie",
          re.search(r"^(?:Packages=|\s+)python3-gi\s*$", packages, re.M) is not None)
    composition = COMPOSITION.read_text().splitlines()
    check("the Snow composition includes shared/suite/trixie/snow.conf",
          "Include=%D/shared/suite/trixie/snow.conf" in composition)
    check("snow-gtk-style ships and is executable", os.access(STYLE, os.X_OK))
    if not STYLE.is_file():
        return
    style = load_style()
    check("the style service names the shipped themes",
          (style.DARK, style.LIGHT) == (THEME.name, LIGHT.name))
    check_style_program(style)

    with tempfile.TemporaryDirectory() as tmp:
        home, data = Path(tmp, "home"), Path(tmp, "home/.local/share")
        before, after = Path(tmp, "before"), Path(tmp, "after")
        system = [str(before), "/usr/share/", str(after)]

        def owns():
            return style.owns_theme(str(data), str(home), system)

        (after / "themes/Snow").mkdir(parents=True)
        (home / ".themes/Other").mkdir(parents=True)
        check("the image's themes are used without another Snow before them", owns())
        for place in (data / "themes", home / ".themes", before / "themes"):
            for name in ("Snow", "Snow-light"):
                (place / name).mkdir(parents=True)
                check(f"{(place / name).relative_to(tmp)} wins over the image's theme",
                      not owns())
                (place / name).rmdir()


def check_libadwaita():
    """Checks 3 and 4. Scope the entire colour layer, including legacy names."""
    shared = TREE / LIBADWAITA
    check("the shared libadwaita import target ships and applies no CSS",
          shared.is_file() and not strip_comments(shared.read_text()).strip())

    def absent(path):
        return not (path.exists() or path.is_symlink())

    check("trixie does not replace the inert shared import target", absent(TRIXIE / LIBADWAITA))
    for tree in (TREE, TRIXIE):
        check(f"{tree.relative_to(REPO)} ships no GTK 4 user stylesheet", absent(tree / SKEL))
    skel = FORKY / SKEL
    check("forky skel ships just the one-line libadwaita import",
          skel.is_file() and skel.read_text() == f'@import url("file:///{LIBADWAITA}");\n')

    css_path = FORKY / LIBADWAITA
    css = strip_comments(css_path.read_text()).strip() if css_path.is_file() else ""
    colour = r"(?:#[0-9a-fA-F]{6}|rgb\(\d+ \d+ \d+ / \d+%\))"
    variable = rf"--([a-z-]+):\s*({colour});"
    named = rf"@define-color\s+([a-z_]+)\s+({colour});"
    layer = re.fullmatch(
        re.escape(DARK_NORMAL) + r"\s*\{\s*"
        rf":root\s*\{{(?P<variables>(?:\s*{variable})+)\s*\}}"
        rf"(?P<named>(?:\s*{named})+)\s*"
        rf"banner\s*\{{\s*--banner-color:\s*{colour};\s*\}}\s*"
        rf"toast\s*\{{\s*background-color:\s*{colour};\s*\}}\s*\}}", css)
    check("all forky palette rules are colour-only and inside the dark, normal-contrast query",
          layer is not None)
    check("forky does not set accent variables or named colours",
          not re.search(r"(?:--|@define-color\s+)accent", css))
    if layer:
        variables = dict(re.findall(variable, layer["variables"]))
        names = dict(re.findall(named, layer["named"]))
        check("forky restores Snow's blue window, view and sidebar",
              {"window-bg-color": "#081b2d", "view-bg-color": "#06111d",
               "sidebar-bg-color": "#0d263b"}.items() <= variables.items())
        # These variables have no matching legacy name in libadwaita.
        css_only = ("active-toggle-", "overview-")
        check("forky legacy named colours match the palette variables",
              names == {key.replace("-", "_"): value for key, value in variables.items()
                        if not key.startswith(css_only)})

    fragment = (SUITES / "forky/snow.conf").read_text()
    check("the forky snow tree is only selected for Release=forky",
          re.search(r"^\[Match\]\nRelease=forky\n\s*\[Content\]$", fragment, re.M) is not None
          and "ExtraTrees=%D/shared/suite/forky/snow-tree" in fragment.splitlines())
    check("the Snow composition overlays the forky snow tree after the shared tree",
          re.search(r"^ExtraTrees=%D/shared/snow/tree$.*^Include=%D/shared/suite/forky/snow.conf$",
                    COMPOSITION.read_text(), re.M | re.S) is not None)


def main():
    # 1. the pinned token copy
    digest = hashlib.sha256(TOKENS.read_bytes()).hexdigest()
    check(f"colors.css is the byte copy of core {CORE_COMMIT[:7]}", digest == TOKENS_SHA256,
          f"sha256 {digest}")
    palette = token_palette(TOKENS.read_text())
    check("the pinned tokens yield a palette", len(palette) >= 20, f"{len(palette)} colours")

    # Theme layout
    expected = ["index.theme", "gtk-3.0/gtk.css", "gtk-3.0/gtk-dark.css", "gtk-4.0/gtk.css"]
    for rel in expected:
        check(f"Snow ships {rel}", (THEME / rel).is_file())
    index = (THEME / "index.theme").read_text()
    check("index.theme names GtkTheme=Snow", re.search(r"^GtkTheme=Snow$", index, re.M) is not None)
    gtk3 = (THEME / "gtk-3.0/gtk.css").read_text()
    check("the GTK 3 theme builds on Adwaita dark",
          strip_comments(gtk3).lstrip().startswith(f'@import url("{GTK3_BASE}");'))
    gtk4 = (THEME / "gtk-4.0/gtk.css").read_text()
    check("the GTK 4 theme imports GTK's dark built-in theme",
          strip_comments(gtk4).strip() == f'@import url("{GTK4_BASE}");')

    # 2. every theme colour is a token
    for sheet in sorted(THEME.rglob("*.css")) + [FORKY / LIBADWAITA]:
        if not sheet.is_file():
            continue
        rel = sheet.relative_to(REPO)
        bad = off_palette(sheet.read_text(), palette)
        check(f"{rel} uses only design-token colours", not bad, ", ".join(bad))
    check("an off-token colour fails the palette check",
          off_palette("a { color: #3584e4; background: rgb(0 0 6 / 36%); }", palette)
          == ["#3584e4", "rgb(0 0 6"])
    check("token colours with any alpha pass the palette check",
          not off_palette("a { color: #47b8ef; border-color: rgba(162, 222, 255, .18); }", palette))

    check_libadwaita()

    # 5. the defaults name the shipped theme and an installed font
    override = OVERRIDE.read_text()
    section = re.search(r"^\[org\.gnome\.desktop\.interface\]\n(.*?)(?=^\[|\Z)", override, re.M | re.S)
    keys = dict(re.findall(r"^([a-z-]+)=(.*)$", section.group(1) if section else "", re.M))
    check("gtk-theme is 'Snow'", keys.get("gtk-theme") == "'Snow'", keys.get("gtk-theme", "unset"))
    check("color-scheme is 'prefer-dark'", keys.get("color-scheme") == "'prefer-dark'",
          keys.get("color-scheme", "unset"))
    packages = "\n".join(line for line in PACKAGES.read_text().splitlines()
                         if not line.lstrip().startswith("#"))
    for key in ("font-name", "document-font-name"):
        value = keys.get(key, "")
        family = re.sub(r"^'(.*?)\s+\d+(\.\d+)?'$", r"\1", value)
        package = FONT_PACKAGES.get(family)
        check(f"{key} {value} has a known font package", package is not None)
        if package:
            check(f"shared/packages/snow installs {package} for {key}",
                  re.search(rf"(^Packages=|^\s+){re.escape(package)}\s*$", packages, re.M)
                  is not None)

    # 8. GTK 4 without libadwaita follows the light style
    check_light_style()

    # 6. local GTK 3 rules preserve undecorated backdrop/disabled buttons
    check_flat_buttons(gtk3)

    # 7. the day/night wallpaper
    generated = subprocess.run([sys.executable, "-I", str(WALLPAPER_GENERATOR), "--check"],
                               capture_output=True, text=True)
    check("the wallpaper SVGs are the generator's current output", generated.returncode == 0,
          (generated.stdout + generated.stderr).strip())
    for variant, path in WALLPAPER.items():
        svg = TREE / path.lstrip("/")
        check(f"the {variant} wallpaper {path} ships", svg.is_file())
        if svg.is_file():
            bad = svg_off_palette(svg.read_text(), palette)
            check(f"the {variant} wallpaper paints only design-token colours", not bad,
                  ", ".join(bad[:5]))
    check("a named or off-token paint fails the wallpaper palette check",
          svg_off_palette('<rect fill="white"/><stop stop-color="#3584e4"/>', palette)
          == ["#3584e4", "white"])
    check("token paints, gradients and none pass the wallpaper palette check",
          not svg_off_palette('<rect fill="url(#sky)" stroke="none"/>'
                              '<circle fill="#edf8ff" fill-opacity="0.4"/>', palette))
    xml = WALLPAPER_XML.read_text() if WALLPAPER_XML.is_file() else ""
    check("snow.xml names the day wallpaper",
          f"<filename>{WALLPAPER['day']}</filename>" in xml)
    check("snow.xml names the night wallpaper",
          f"<filename-dark>{WALLPAPER['night']}</filename-dark>" in xml)
    background = re.search(r"^\[org\.gnome\.desktop\.background\]\n(.*?)(?=^\[|\Z)",
                           override, re.M | re.S)
    bkeys = dict(re.findall(r"^([a-z-]+)=(.*)$", background.group(1) if background else "", re.M))
    check("picture-uri is the day wallpaper",
          bkeys.get("picture-uri") == f"'file://{WALLPAPER['day']}'", bkeys.get("picture-uri", "unset"))
    check("picture-uri-dark is the night wallpaper",
          bkeys.get("picture-uri-dark") == f"'file://{WALLPAPER['night']}'",
          bkeys.get("picture-uri-dark", "unset"))

    print(f"# {PASS} passed, {FAIL} failed")
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
