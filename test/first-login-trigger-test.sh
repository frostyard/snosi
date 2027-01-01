#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Static guard for the first-login trigger (ADR-0028).
#
# Snow and Snowfield start chairlift's first run from exactly one XDG
# autostart entry, /etc/xdg/autostart/org.frostyard.ChairLift.FirstRun.desktop
# (Exec=/usr/bin/chairlift-first-run), and ship the application list
# /usr/share/snow/first-run/apps.json. Sundog and Floe have no first-login
# app. snow-first-setup retired. Base ships a guarded
# /etc/profile.d/snosi-brew.sh instead of first-setup's ~/.bashrc lines.
#
# It checks:
#   1. no tracked build input names snow-first-setup outside comments;
#   2. every product's composed trees (base mkosi.extra plus its composition's
#      ExtraTrees) pass shared/composition/first-login-check.py, the same
#      rules the build finalize applies;
#   3. the finalize is wired into every OCI composition, and every OCI
#      profile includes the composition it expects;
#   4. the shipped apps.json has chairlift's shape, and malformed lists fail;
#   5. the finalize itself, on fixture image trees (missing or
#      non-executable chairlift-first-run, a wrong Exec, zero or two
#      entries, an absent or older ChairLift package, an entry on Sundog or
#      Floe, an unknown IMAGE_ID);
#   6. the brew profile.d file is shellcheck-clean and its guards hold;
#   7. ADR-0028's stale retirement and lab-gate consequences are amended by
#      ADR-0031 (accepted ADRs are immutable).
#
# No root, no network, no image build.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
checker="$root/shared/composition/first-login-check.py"
finalize="$root/shared/composition/first-login.finalize"
apps="$root/shared/snow/tree/usr/share/snow/first-run/apps.json"
entry_rel="etc/xdg/autostart/org.frostyard.ChairLift.FirstRun.desktop"
brew_sh="$root/mkosi.images/base/mkosi.extra/etc/profile.d/snosi-brew.sh"

PASS=0
FAIL=0
pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# --- 1. snow-first-setup is gone from every build input ----------------------
# Comments, prose, tests and this guard's checker may name it; nothing that
# installs or builds may. Tracked symlinks (agent-context aliases of
# AGENTS.md, such as .cursorrules) are skipped: their targets are scanned
# where they are tracked as files.
scan_first_setup() { # repo root -> "scanned N" then one hit per line
    local repo=$1 rel found status count=0
    while IFS= read -r -d '' rel; do
        [[ -f $repo/$rel && ! -L $repo/$rel ]] || continue
        count=$((count + 1))
        # grep: 0 match, 1 no match, 2 or more an error (fails the scan).
        found=$(grep -nIE '\bsnow-first-setup\b' "$repo/$rel") && status=0 || status=$?
        if (( status > 1 )); then
            printf 'scan error %s (grep exit %d)\n' "$rel" "$status"
            return 1
        fi
        found=$(grep -vE '^[0-9]+:[[:space:]]*#' <<<"$found") || true
        [[ -z $found ]] || printf '%s\n' "$found" | sed "s|^|$rel:|"
    done < <(git -C "$repo" ls-files -z \
        | grep -zv -e '^docs/' -e '^\.memory/' -e '^test/' -e '\.md$' \
            -e '^shared/composition/first-login-check\.py$')
    printf 'scanned %d\n' "$count"
}
scan_status=0
out=$(scan_first_setup "$root") || scan_status=$?
scanned=${out##*scanned }
hits=$(grep -v '^scanned ' <<<"$out" || true)
if (( scan_status != 0 )); then
    fail "the snow-first-setup scan failed: $out"
elif [[ ! $scanned =~ ^[0-9]+$ || $scanned -lt 100 ]]; then
    fail "scanned only $scanned tracked files for snow-first-setup"
elif [[ -z $hits ]]; then
    pass "no build input names snow-first-setup ($scanned files)"
else
    fail "build inputs still name snow-first-setup:"
    printf '#   %s\n' "$hits" >&2
fi
# Self-check on a fixture repository: a package line and a build-script line
# are hits; comments, docs, tests and a symlink to a hit file are not.
fx="$tmp/scan-fixture"
mkdir -p "$fx/shared/packages/snow" "$fx/docs" "$fx/test" "$fx/scripts"
printf '[Content]\n# snow-first-setup retired\nPackages=frostyard-chairlift\n         snow-first-setup\n' \
    >"$fx/shared/packages/snow/mkosi.conf"
printf 'apt-get install -y snow-first-setup\n' >"$fx/scripts/build.chroot"
printf 'snow-first-setup\n' >"$fx/docs/note.txt"
printf 'snow-first-setup\n' >"$fx/test/case.sh"
printf 'snow-first-setup\n' >"$fx/NOTES.md"
ln -s scripts/build.chroot "$fx/.cursorrules"
git -C "$fx" init -q && git -C "$fx" add -A
fx_out=$(scan_first_setup "$fx")
fx_want=$'shared/packages/snow/mkosi.conf:4:         snow-first-setup\nscripts/build.chroot:1:apt-get install -y snow-first-setup\nscanned 2'
if [[ $(sort <<<"$fx_out") == "$(sort <<<"$fx_want")" ]]; then
    pass "snow-first-setup scan self-check: 2 hits, comments/docs/tests/symlinks skipped"
else
    fail "snow-first-setup scan self-check (got: $fx_out)"
fi
# An unreadable tracked file is a scan error, not "no match".
chmod 000 "$fx/scripts/build.chroot"
if [[ -r $fx/scripts/build.chroot ]]; then
    pass "snow-first-setup scan self-check: unreadable file (skipped: running as root)"
elif fx_out=$(scan_first_setup "$fx" 2>/dev/null); then
    fail "snow-first-setup scan self-check: an unreadable file was not an error (got: $fx_out)"
elif [[ $fx_out == *"scan error scripts/build.chroot (grep exit 2)"* ]]; then
    pass "snow-first-setup scan self-check: an unreadable file fails the scan"
else
    fail "snow-first-setup scan self-check: an unreadable file fails the scan (got: $fx_out)"
fi
chmod 0644 "$fx/scripts/build.chroot"

# --- 2. composed trees pass the image rules ----------------------------------
# Each product gets the base tree and its composition's ExtraTrees, in order,
# plus a stand-in /usr/bin/chairlift-first-run (the deb supplies the real one
# at build time; the finalize checks it there).
# errexit is off inside `if ! dest=$(compose ...)`, so every step returns
# its own failure.
compose() { # product composition -> root path on stdout
    local product=$1 composition=$2 dest="$tmp/compose-$1" conf tree listing
    local -a trees=()
    conf="$root/shared/composition/$composition/mkosi.conf"
    [[ -r $conf ]] || { echo "cannot read $conf" >&2; return 1; }
    listing=$(sed -n 's/^ExtraTrees=//p' "$conf") || return 1
    [[ -n $listing ]] && mapfile -t trees <<<"$listing"
    (( ${#trees[@]} > 0 )) || { echo "$conf lists no ExtraTrees" >&2; return 1; }
    mkdir -p "$dest" || return 1
    cp -a "$root/mkosi.images/base/mkosi.extra/." "$dest/" || return 1
    for tree in "${trees[@]}"; do
        tree=${tree//%D/$root}
        [[ -d $tree ]] || { echo "missing ExtraTrees $tree" >&2; return 1; }
        cp -a "$tree/." "$dest/" || return 1
    done
    printf '%s\n' "$dest"
}
for pair in snow:snow snowfield:snow sundog:sundog floe:floe; do
    product=${pair%%:*} composition=${pair#*:}
    if ! dest=$(compose "$product" "$composition"); then
        fail "$product: compose its trees"
        continue
    fi
    if [[ $product == snow || $product == snowfield ]]; then
        mkdir -p "$dest/usr/bin"
        printf '#!/bin/sh\nexit 0\n' >"$dest/usr/bin/chairlift-first-run"
        chmod 0755 "$dest/usr/bin/chairlift-first-run"
    fi
    if out=$(python3 "$checker" image "$product" "$dest" 2>&1); then
        pass "$product composed trees: ${out#first-login-check: }"
    else
        fail "$product composed trees: $out"
    fi
done

# --- 3. wiring ----------------------------------------------------------------
for composition in snow sundog floe; do
    if grep -qx 'FinalizeScripts=%D/shared/composition/first-login.finalize' \
        "$root/shared/composition/$composition/mkosi.conf"; then
        pass "$composition composition wires first-login.finalize"
    else
        fail "$composition composition does not wire first-login.finalize"
    fi
done
for pair in snow:snow snowfield:snow sundog:sundog floe:floe; do
    product=${pair%%:*} composition=${pair#*:}
    if grep -qx "Include=%D/shared/composition/$composition/mkosi.conf" \
        "$root/mkosi.profiles/$product/mkosi.conf"; then
        pass "$product profile includes the $composition composition"
    else
        fail "$product profile does not include the $composition composition"
    fi
done
if grep -q 'shared/snow/tree' "$root/shared/composition/sundog/mkosi.conf" \
    "$root/shared/composition/floe/mkosi.conf"; then
    fail "Sundog or Floe composes shared/snow/tree (the first-run entry would ship)"
else
    pass "only the Snow composition carries shared/snow/tree"
fi
if [[ -x $finalize ]]; then
    pass "first-login.finalize is executable"
else
    fail "first-login.finalize is not executable"
fi
if [[ -x $checker ]]; then
    pass "first-login-check.py is executable"
else
    fail "first-login-check.py is not executable"
fi

# --- 4. apps.json shape and Thunderbird ID -----------------------------------
if out=$(cd "$root" && python3 "$checker" apps "${apps#"$root"/}" 2>&1); then
    pass "shipped apps.json: ${out#first-login-check: }"
else
    fail "shipped apps.json: $out"
fi
# The retired ref must not come back in any category.
if python3 - "$apps" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as source:
    apps = json.load(source)
ids = {entry["id"] for category in apps.values() for entry in category}
sys.exit(not ("org.mozilla.thunderbird_esr" in ids and "org.mozilla.Thunderbird" not in ids))
PY
then
    pass "shipped apps.json offers Thunderbird ESR, not the retired ID"
else
    fail "shipped apps.json must offer org.mozilla.thunderbird_esr, not org.mozilla.Thunderbird"
fi
apps_case() { # description json [reason the rejection must name]
    local description=$1 json=$2 named=$3 out status=0
    printf '%s' "$json" >"$tmp/apps.json"
    out=$(python3 "$checker" apps "$tmp/apps.json" 2>&1) || status=$?
    if [[ $status -eq 0 ]]; then
        fail "apps.json self-check: $description was accepted"
    elif [[ $out == *"$named"* ]]; then
        pass "apps.json self-check: $description is rejected"
    else
        fail "apps.json self-check: $description is rejected for: $named (got: $out)"
    fi
}
apps_case "invalid JSON" '{"browsers": [' "invalid JSON"
apps_case "an array at the top" '[]' "non-empty object"
apps_case "an empty object" '{}' "non-empty object"
apps_case "an empty category" '{"office": []}' "non-empty list"
apps_case "an entry with no name" '{"office": [{"id": "org.libreoffice.LibreOffice"}]}' "has no name"
apps_case "a two-element id" '{"office": [{"name": "X", "id": "org.example"}]}' "invalid Flatpak"
apps_case "an element that starts with a digit" '{"office": [{"name": "X", "id": "org.1example.App"}]}' "invalid Flatpak"
apps_case "a dash before the last element" '{"office": [{"name": "X", "id": "org.ex-ample.App"}]}' "invalid Flatpak"
apps_case "a space in the id" '{"office": [{"name": "X", "id": "org.example.My App"}]}' "invalid Flatpak"
apps_case "a non-boolean active" '{"office": [{"name": "X", "id": "org.example.App", "active": "no"}]}' "non-boolean active"
apps_case "an unknown field" '{"office": [{"name": "X", "id": "org.example.App", "url": "x"}]}' "unknown fields"
apps_case "an id in two categories" \
    '{"office": [{"name": "X", "id": "org.example.App"}], "utilities": [{"name": "Y", "id": "org.example.App"}]}' \
    "appears in"
apps_case "a duplicate category key" \
    '{"office": [{"name": "X", "id": "org.example.App"}], "office": [{"name": "Y", "id": "org.example.Two"}]}' \
    "duplicate key"
python3 - "$tmp/apps.json" <<'PY'
import json, sys
app = {"name": "X", "id": "org.example.App"}
big = {"misc": [dict(app, id=f"org.example.App{i}", name="X" * 200) for i in range(5000)]}
open(sys.argv[1], "w").write(json.dumps(big))
PY
if out=$(python3 "$checker" apps "$tmp/apps.json" 2>&1); then
    fail "apps.json self-check: a list over 1 MiB was accepted"
elif [[ $out == *"larger than 1048576 bytes"* ]]; then
    pass "apps.json self-check: a list over 1 MiB is rejected (chairlift hides it)"
else
    fail "apps.json self-check: a list over 1 MiB is rejected for its size (got: $out)"
fi
# On-disk bytes count, not decoded text: CRLF must not shrink the size.
python3 - "$tmp/apps.json" <<'PY'
import sys
body = b'{"misc": [{"name": "X", "id": "org.example.App"}]}'
open(sys.argv[1], "wb").write(body + b"\r\n" * 600000)
PY
if out=$(python3 "$checker" apps "$tmp/apps.json" 2>&1); then
    fail "apps.json self-check: a list over 1 MiB on disk only through CRLF was accepted"
elif [[ $out == *"larger than 1048576 bytes"* ]]; then
    pass "apps.json self-check: a list over 1 MiB on disk only through CRLF is rejected"
else
    fail "apps.json self-check: a CRLF-padded list is rejected for its size (got: $out)"
fi
printf '{"misc": [{"name": "X", "id": "org.example.App"}]}\r\n' >"$tmp/apps.json"
if python3 "$checker" apps "$tmp/apps.json" >/dev/null 2>&1; then
    pass "apps.json self-check: a small list with a CRLF line end passes"
else
    fail "apps.json self-check: a small list with a CRLF line end passes"
fi
printf '\xff{}' >"$tmp/apps.json"
if out=$(python3 "$checker" apps "$tmp/apps.json" 2>&1); then
    fail "apps.json self-check: a non-UTF-8 list was accepted"
elif [[ $out == *"not UTF-8"* ]]; then
    pass "apps.json self-check: a non-UTF-8 list is rejected"
else
    fail "apps.json self-check: a non-UTF-8 list is rejected as not UTF-8 (got: $out)"
fi
printf '%s' '{"misc": [{"name": "X", "id": "io.gitlab.librewolf-community", "active": false}, {"name": "Y", "id": "org.example.Two", "active": null}]}' >"$tmp/apps.json"
if python3 "$checker" apps "$tmp/apps.json" >/dev/null 2>&1; then
    pass "apps.json self-check: a dash in the last element, active=false and active=null pass"
else
    fail "apps.json self-check: a dash in the last element, active=false and active=null pass"
fi

# --- 5. the finalize on fixture image trees ----------------------------------
good_entry='[Desktop Entry]
Type=Application
Name=Snow Manager First Run
Exec=/usr/bin/chairlift-first-run
NoDisplay=true'
chairlift_status() { # fixture root, version, optional dpkg status
    mkdir -p "$1/var/lib/dpkg"
    cat >"$1/var/lib/dpkg/status" <<EOF
Package: frostyard-chairlift
Status: ${3:-install ok installed}
Architecture: all
Version: $2
Maintainer: Fixture <fixture@example.invalid>
Description: first-login package version fixture
EOF
}
make_image() { # name with_trigger(yes|no) -> root path
    local dest="$tmp/image-$1"
    rm -rf "$dest"
    mkdir -p "$dest/etc/xdg/autostart" "$dest/usr/bin" "$dest/usr/share/snow/first-run"
    printf '[Desktop Entry]\nType=Application\nName=Other\nExec=/usr/bin/other\n' \
        >"$dest/etc/xdg/autostart/org.example.Other.desktop"
    if [[ $2 == yes ]]; then
        printf '%s\n' "$good_entry" >"$dest/$entry_rel"
        printf '#!/bin/sh\nexit 0\n' >"$dest/usr/bin/chairlift-first-run"
        chmod 0755 "$dest/usr/bin/chairlift-first-run"
        cp "$apps" "$dest/usr/share/snow/first-run/apps.json"
        chairlift_status "$dest" 0.23.0
    fi
    printf '%s\n' "$dest"
}
run_finalize() { # image_id buildroot -> output; status of the finalize
    BUILDROOT="$2" SRCDIR="$root" IMAGE_ID="$1" "$finalize" 2>&1
}
expect() { # description pass|reject image_id buildroot [text the rejection must name]
    local description=$1 want=$2 image_id=$3 dir=$4 named=${5:-} out status=0
    out=$(run_finalize "$image_id" "$dir") || status=$?
    if [[ $want == pass && $status -eq 0 ]]; then
        pass "finalize: $description passes"
    elif [[ $want == pass ]]; then
        fail "finalize: $description passes (got: $out)"
    elif [[ $status -eq 0 ]]; then
        fail "finalize: $description was not detected"
    elif [[ $out == *"$named"* ]]; then
        pass "finalize: $description is detected"
    else
        fail "finalize: $description is detected and names: $named (got: $out)"
    fi
}

dir=$(make_image snow-good yes)
expect "Snow with one chairlift trigger" pass snow "$dir"
expect "Snowfield with one chairlift trigger" pass snowfield "$dir"
printf '\n[Desktop Action Settings]\nName=Settings\nExec=/usr/bin/chairlift\n' >>"$dir/$entry_rel"
expect "a [Desktop Action] Exec beside the right entry Exec" pass snow "$dir"

dir=$(make_image older-chairlift yes)
chairlift_status "$dir" 0.22.0
expect "Snow with older ChairLift" reject snow "$dir" "frostyard-chairlift 0.22.0 is older than 0.23.0"
chairlift_status "$dir" '0.23.0~rc1'
expect "Snowfield with pre-release ChairLift" reject snowfield "$dir" "frostyard-chairlift 0.23.0~rc1 is older than 0.23.0"
chairlift_status "$dir" 0.23.1
expect "Snowfield with newer ChairLift" pass snowfield "$dir"
chairlift_status "$dir" 0.23.1 'deinstall ok config-files'
expect "Snow with only residual ChairLift config" reject snow "$dir" "requires installed frostyard-chairlift >= 0.23.0"
: >"$dir/var/lib/dpkg/status"
expect "Snow with no installed ChairLift package record" reject snow "$dir" "requires installed frostyard-chairlift >= 0.23.0"

dir=$(make_image no-binary yes)
rm "$dir/usr/bin/chairlift-first-run"
expect "a missing /usr/bin/chairlift-first-run" reject snow "$dir" "/usr/bin/chairlift-first-run is missing"

dir=$(make_image noexec yes)
chmod 0644 "$dir/usr/bin/chairlift-first-run"
expect "a non-executable chairlift-first-run" reject snowfield "$dir" "not an executable regular file"

for mode in 0700 0750 0754; do
    dir=$(make_image "mode-$mode" yes)
    chmod "$mode" "$dir/usr/bin/chairlift-first-run"
    expect "chairlift-first-run with mode $mode (not executable by every user)" \
        reject snow "$dir" "not an executable regular file for every user"
done
dir=$(make_image mode-0711 yes)
chmod 0711 "$dir/usr/bin/chairlift-first-run"
expect "chairlift-first-run with mode 0711" pass snow "$dir"

dir=$(make_image dir-binary yes)
rm "$dir/usr/bin/chairlift-first-run"
mkdir -m 0755 "$dir/usr/bin/chairlift-first-run"
expect "a directory at /usr/bin/chairlift-first-run" reject snow "$dir" "not an executable regular file"

dir=$(make_image link-binary yes)
mv "$dir/usr/bin/chairlift-first-run" "$dir/usr/bin/chairlift-first-run.real"
ln -s /usr/bin/chairlift-first-run.real "$dir/usr/bin/chairlift-first-run"
expect "an absolute symlink resolved inside BUILDROOT" pass snow "$dir"

for bad_exec in '/usr/bin/chairlift --first-run' 'chairlift-first-run' \
    '/usr/bin/chairlift-first-run --force' '/usr/local/bin/chairlift-first-run'; do
    dir=$(make_image wrong-exec yes)
    sed -i "s|^Exec=.*|Exec=$bad_exec|" "$dir/$entry_rel"
    expect "Exec=$bad_exec" reject snow "$dir" "it must be exactly /usr/bin/chairlift-first-run"
done

dir=$(make_image no-exec-key yes)
sed -i '/^Exec=/d' "$dir/$entry_rel"
expect "a chairlift entry with no Exec" reject snow "$dir" "it must be exactly"

dir=$(make_image zero no)
expect "Snow with zero first-login entries" reject snow "$dir" "found 0: none"

dir=$(make_image two yes)
printf '[Desktop Entry]\nType=Application\nName=SNOW First Setup\nExec=snow-first-setup --autostart\nNoDisplay=true\n' \
    >"$dir/etc/xdg/autostart/org.frostyard.FirstSetup.autostart.desktop"
expect "Snow with chairlift and first-setup entries" reject snow "$dir" "found 2"

dir=$(make_image two-by-exec yes)
printf '[Desktop Entry]\nType=Application\nName=Setup\nExec=/usr/bin/chairlift-first-run\n' \
    >"$dir/etc/xdg/autostart/zz-renamed.desktop"
expect "a second entry under another name, found by Exec" reject snowfield "$dir" "found 2"

dir=$(make_image skel yes)
mkdir -p "$dir/etc/skel/.config/autostart"
printf '[Desktop Entry]\nType=Application\nName=Setup\nExec=chairlift --first-run\n' \
    >"$dir/etc/skel/.config/autostart/setup.desktop"
expect "a second entry in /etc/skel autostart" reject snow "$dir" "found 2"

dir=$(make_image quoted-second yes)
printf '[Desktop Entry]\nType=Application\nName=Setup\nExec="/usr/bin/chairlift-first-run"\n' \
    >"$dir/etc/xdg/autostart/setup.desktop"
expect "a second entry with a quoted Exec program" reject snow "$dir" "found 2"

dir=$(make_image quoted-sundog no)
printf '[Desktop Entry]\nType=Application\nName=Setup\nExec="chairlift" "--first-run"\n' \
    >"$dir/etc/xdg/autostart/setup.desktop"
expect "a quoted chairlift --first-run entry on Sundog" reject sundog "$dir" "must ship no first-login entry"

dir=$(make_image bad-quote yes)
printf '[Desktop Entry]\nType=Application\nName=Other\nExec="/usr/bin/other\n' \
    >"$dir/etc/xdg/autostart/org.example.Other.desktop"
expect "an entry with unbalanced Exec quoting" reject snow "$dir" "cannot parse Exec"

for condition in 'OnlyShowIn=KDE;' 'NotShowIn=GNOME;' 'X-GNOME-Autostart-enabled=false' 'Type=Link'; do
    dir=$(make_image "gnome-off" yes)
    if [[ $condition == Type=* ]]; then
        sed -i "s/^Type=.*/$condition/" "$dir/$entry_rel"
    else
        printf '%s\n' "$condition" >>"$dir/$entry_rel"
    fi
    expect "the chairlift entry with $condition (GNOME starts none)" reject snow "$dir" "found 0"
done
dir=$(make_image no-type yes)
sed -i '/^Type=/d' "$dir/$entry_rel"
expect "the chairlift entry with no Type (GNOME starts none)" reject snow "$dir" "found 0"
dir=$(make_image empty-only yes)
printf 'OnlyShowIn=\n' >>"$dir/$entry_rel"
expect "the chairlift entry with an empty OnlyShowIn= (GNOME starts none)" reject snow "$dir" "found 0"
# The guard models only Type, Hidden, X-GNOME-Autostart-enabled, OnlyShowIn
# and NotShowIn; any other launch condition on the canonical entry fails.
for condition in 'OnlyShowIn=GNOME;Unity;' 'TryExec=/usr/bin/not-installed' \
    'AutostartCondition=unless-exists foo' 'X-GNOME-Autostart-Phase=Initialization' \
    'X-GNOME-Autostart-Delay=600'; do
    dir=$(make_image "extra-key" yes)
    printf '%s\n' "$condition" >>"$dir/$entry_rel"
    expect "the chairlift entry with ${condition%%=*}=" reject snow "$dir" \
        "keys the guard does not validate: ${condition%%=*}"
done
dir=$(make_image terminal yes)
printf 'Terminal=true\n' >>"$dir/$entry_rel"
expect "the chairlift entry with Terminal=true" reject snow "$dir" "must not set Terminal=true"
dir=$(make_image localized yes)
printf 'Name[de]=Snow Manager Ersteinrichtung\nComment[fr]=Configurer\nIcon=org.frostyard.ChairLift\nTerminal=false\n' \
    >>"$dir/$entry_rel"
expect "the chairlift entry with localized names, Icon and Terminal=false" pass snow "$dir"

dir=$(make_image first-setup-only no)
printf '[Desktop Entry]\nType=Application\nName=SNOW First Setup\nExec=snow-first-setup --autostart\n' \
    >"$dir/etc/xdg/autostart/org.frostyard.FirstSetup.autostart.desktop"
expect "Snow with only the first-setup entry" reject snow "$dir" "not /$entry_rel"

dir=$(make_image hidden yes)
printf 'Hidden=true\n' >>"$dir/$entry_rel"
expect "a hidden chairlift entry (no trigger)" reject snow "$dir" "found 0"

dir=$(make_image disabled-extra yes)
printf '[Desktop Entry]\nName=SNOW First Setup\nExec=snow-first-setup --autostart\nX-GNOME-Autostart-enabled=false\n' \
    >"$dir/etc/xdg/autostart/org.frostyard.FirstSetup.autostart.desktop"
expect "a disabled first-setup entry left beside the trigger" reject snow "$dir" "disabled first-login entries"

dir=$(make_image malformed yes)
printf 'garbage line\n' >>"$dir/$entry_rel"
expect "a malformed chairlift entry" reject snow "$dir" "not a key=value line"

dir=$(make_image no-apps yes)
rm "$dir/usr/share/snow/first-run/apps.json"
expect "a missing apps.json" reject snow "$dir" "cannot read /usr/share/snow/first-run/apps.json"

dir=$(make_image bad-apps yes)
printf '{"office": []}' >"$dir/usr/share/snow/first-run/apps.json"
expect "a malformed apps.json" reject snow "$dir" "non-empty list"

dir=$(make_image sundog-empty no)
expect "Sundog with no first-login entry" pass sundog "$dir"
expect "Floe with no first-login entry" pass floe "$dir"

dir=$(make_image sundog-entry yes)
expect "Sundog with the chairlift entry" reject sundog "$dir" "sundog must ship no first-login entry"
expect "Floe with the chairlift entry" reject floe "$dir" "floe must ship no first-login entry"

dir=$(make_image sundog-hidden no)
printf '%s\nHidden=true\n' "$good_entry" >"$dir/$entry_rel"
expect "Sundog with a hidden chairlift entry" reject sundog "$dir" "must ship no first-login entry"

dir=$(make_image unknown yes)
expect "an unknown IMAGE_ID" reject firn-installer "$dir" "no first-login rule"

out=$(env -u IMAGE_ID BUILDROOT="$dir" SRCDIR="$root" "$finalize" 2>&1) && status=0 || status=$?
if [[ $status -ne 0 && $out == *"IMAGE_ID not set"* ]]; then
    pass "finalize: a missing IMAGE_ID fails"
else
    fail "finalize: a missing IMAGE_ID fails (status $status: $out)"
fi

# --- 6. brew profile.d --------------------------------------------------------
if [[ -f $brew_sh ]]; then
    pass "base ships etc/profile.d/snosi-brew.sh"
else
    fail "base does not ship etc/profile.d/snosi-brew.sh"
fi
if ! command -v shellcheck >/dev/null; then
    fail "shellcheck is not installed"
elif shellcheck -s sh "$brew_sh"; then
    pass "snosi-brew.sh is shellcheck-clean (sh)"
else
    fail "snosi-brew.sh is not shellcheck-clean (sh)"
fi
# Run the real file with its brew path pointed at a fixture prefix, and with
# an `id` shim, so both guards are exercised without root or Homebrew.
fake="$tmp/brewprefix"
mkdir -p "$fake/bin" "$tmp/shim"
sed "s|/home/linuxbrew/.linuxbrew/bin/brew|$fake/bin/brew|g" "$brew_sh" >"$tmp/brew.sh"
if grep -q '/home/linuxbrew/.linuxbrew/bin/brew' "$tmp/brew.sh" \
    || [[ $(grep -c "\[ -x $fake/bin/brew \]" "$tmp/brew.sh") -ne 1 ]]; then
    fail "snosi-brew.sh must guard on [ -x /home/linuxbrew/.linuxbrew/bin/brew ] once"
else
    pass "snosi-brew.sh guards on [ -x /home/linuxbrew/.linuxbrew/bin/brew ]"
fi
printf '#!/bin/sh\necho "export SNOSI_BREW_TEST=loaded"\n' >"$fake/bin/brew"
# shellcheck disable=SC2016  # the shim expands SHIM_UID when it runs
printf '#!/bin/sh\necho "${SHIM_UID:-1000}"\n' >"$tmp/shim/id"
chmod 0755 "$tmp/shim/id"
brew_case() { # description expect(loaded|unset) uid brew_mode
    local description=$1 want=$2 uid=$3 mode=$4 got shell
    if [[ -e $fake/bin/brew ]]; then chmod "$mode" "$fake/bin/brew"; fi
    for shell in sh bash; do
        got=$(SHIM_UID=$uid PATH="$tmp/shim:$PATH" "$shell" -c \
            ". '$tmp/brew.sh'; printf '%s' \"\${SNOSI_BREW_TEST:-unset}\"" 2>&1) || got="error: $got"
        if [[ $got == "$want" ]]; then
            pass "snosi-brew.sh ($shell): $description"
        else
            fail "snosi-brew.sh ($shell): $description (want $want, got $got)"
        fi
    done
}
brew_case "a user with brew installed gets the environment" loaded 1000 0755
brew_case "root never takes the brew prefix" unset 0 0755
brew_case "no environment when brew is not executable" unset 1000 0644
rm "$fake/bin/brew"
brew_case "no environment and no error when brew is absent" unset 1000 0755

# --- 7. ADR records stay true ------------------------------------------------
# ADR-0028's consequences named a soak, a deb kept in APT and a lab gate that
# did not hold. Accepted ADRs are immutable, so ADR-0031 amends them. Every
# check is unconditional: a missing or unreadable record is a failure.
adr_records() { # docs dir -> one problem per line; exit 1 on any problem
    local docs=$1 problems=() status28
    local adr28="$docs/adr/0028-first-login-runs-chairlift-first-run.md"
    local adr31="$docs/adr/0031-first-setup-retired-without-a-soak.md"
    if [[ ! -r $adr28 ]]; then
        problems+=("ADR-0028 is missing")
    else
        status28=$(grep -m1 '^- \*\*Status:\*\*' "$adr28" || true)
        [[ $status28 == *'amended by [ADR-0031](0031-first-setup-retired-without-a-soak.md)'* ]] \
            || problems+=("ADR-0028 status names no ADR-0031 amendment: ${status28:-none}")
    fi
    if [[ ! -r $adr31 ]]; then
        problems+=("ADR-0031 is missing")
    else
        grep -q '^- \*\*Status:\*\* Accepted' "$adr31" || problems+=("ADR-0031 is not Accepted")
        grep -q "withdrawn from the \`trixie\` suite" "$adr31" || problems+=("ADR-0031 omits the withdrawn deb")
        grep -q 'needs a republication first' "$adr31" || problems+=("ADR-0031 omits the revert path")
        grep -q 'its gate status lives in lab' "$adr31" || problems+=("ADR-0031 omits the lab gate owner")
    fi
    if [[ ! -r $docs/README.md ]] \
        || ! grep -q '(adr/0031-first-setup-retired-without-a-soak.md)' "$docs/README.md"; then
        problems+=("docs/README.md does not index ADR-0031")
    fi
    (( ${#problems[@]} == 0 )) && return 0
    printf '%s\n' "${problems[@]}"
    return 1
}
if out=$(adr_records "$root/docs"); then
    pass "ADR records: ADR-0028 points to ADR-0031, which records the withdrawn deb, the revert path and the lab gate owner"
else
    fail "ADR records: $(tr '\n' ';' <<<"$out")"
fi
adr_case() { # description problem-the-check-must-name; fixture in $tmp/adr
    local description=$1 want=$2 out
    if out=$(adr_records "$tmp/adr"); then
        fail "ADR records self-check: $description passes"
    elif [[ $out == *"$want"* ]]; then
        pass "ADR records self-check: $description is detected"
    else
        fail "ADR records self-check: $description gives the wrong problem: $out"
    fi
}
adr_fixture() { rm -rf "$tmp/adr"; mkdir -p "$tmp/adr"; cp -R "$root/docs/adr" "$root/docs/README.md" "$tmp/adr/"; }
adr_fixture; rm "$tmp/adr/adr/0028-first-login-runs-chairlift-first-run.md"
adr_case "a missing ADR-0028" "ADR-0028 is missing"
adr_fixture; sed -i 's/^- \*\*Status:\*\* Accepted;.*/- **Status:** Accepted/' "$tmp/adr/adr/0028-first-login-runs-chairlift-first-run.md"
adr_case "ADR-0028 without its amendment pointer" "names no ADR-0031 amendment"
adr_fixture; sed -i '/^- \*\*Status:\*\*/d; /soak/d; /gates the lane/d' "$tmp/adr/adr/0028-first-login-runs-chairlift-first-run.md"
adr_case "ADR-0028 with no status line and no stale text" "names no ADR-0031 amendment"
adr_fixture; rm "$tmp/adr/adr/0031-first-setup-retired-without-a-soak.md"
adr_case "a missing ADR-0031" "ADR-0031 is missing"
adr_fixture; sed -i 's/needs a republication first/can be reverted/' "$tmp/adr/adr/0031-first-setup-retired-without-a-soak.md"
adr_case "ADR-0031 without the revert path" "omits the revert path"
adr_fixture; sed -i '/0031-first-setup-retired-without-a-soak.md/d' "$tmp/adr/README.md"
adr_case "an index without ADR-0031" "does not index ADR-0031"

printf '# Results: %d passed, %d failed, %d total\n' "$PASS" "$FAIL" "$((PASS + FAIL))"
[[ $FAIL -eq 0 ]]
