#!/bin/bash
# Static and GIO fixtures for Snow's deployment-owned desktop defaults.
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tree="$root/shared/snow/tree"
list="$tree/etc/xdg/gnome-mimeapps.list"

fail() { echo "default-apps-test: $*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }

[[ -f $list ]] || fail 'shared/snow/tree/etc/xdg/gnome-mimeapps.list is missing'
[[ ! -e $tree/etc/xdg/mimeapps.list ]] || fail 'Snow must not ship mimeapps.list; it would collide with desktop app sysexts'

expected_associations='x-scheme-handler/mailto=org.mozilla.thunderbird_esr.desktop
x-scheme-handler/appstream=io.github.kolunmi.Bazaar.desktop
application/vnd.flatpak.ref=io.github.kolunmi.Bazaar.desktop
application/vnd.flatpak=io.github.kolunmi.Bazaar.desktop
audio/flac=org.gnome.Decibels.desktop
audio/x-flac=org.gnome.Decibels.desktop
application/zip=org.gnome.FileRoller.desktop
application/x-7z-compressed=org.gnome.FileRoller.desktop
application/vnd.rar=org.gnome.FileRoller.desktop
application/x-tar=org.gnome.FileRoller.desktop'
while IFS= read -r line; do
    grep -Fqx "$line" "$list" || fail "missing default association: $line"
done <<< "$expected_associations"

grep -q '^ExtraTrees=%D/shared/snow/tree$' "$root/shared/composition/snow/mkosi.conf" ||
    fail 'Snow composition does not deliver shared/snow/tree'

# Do not associate Flatpak repository files with Bazaar; it does not handle them.
if grep -Eq 'application/vnd\.flatpak\.repo|\.flatpakrepo|flatpakrepo' "$list"; then
    fail 'gnome-mimeapps.list must not associate flatpakrepo with Bazaar'
fi

# The exact shared /usr/share/applications/mimeapps.list name is reserved by
# sysext authors. gnome-mimeapps.list is a different deployment-owned name.
if collision=$(find "$tree" \( -type f -o -type l \) -name mimeapps.list -print -quit) && [[ -n $collision ]]; then
    fail "Snow payload collides with the sysext-owned shared path: $collision"
fi
pass 'static default-app associations and shared-path guards'

command -v gio >/dev/null 2>&1 || fail 'gio is required (libglib2.0-bin)'

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
apps="$work/merged/usr/share/applications"
data="$work/merged/usr/share"
config="$work/config"
system_config="$work/system-config"
bin="$work/bin"
mkdir -p "$apps" "$data" "$config" "$system_config" "$bin" "$work/runtime"
chmod 700 "$work/runtime"
cp "$list" "$system_config/gnome-mimeapps.list"
[[ -f $system_config/gnome-mimeapps.list ]] || fail 'fixture system MIME list is missing'
[[ ! -e $config/mimeapps.list ]] || fail 'fixture unexpectedly starts with a user MIME choice'

make_desktop() {
    local id=$1 exec=$2 mime=$3
    cat > "$apps/$id.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$id
Exec=$exec %u
MimeType=$mime
EOF
}
for executable in thunderbird firefox bazaar warehouse file-roller nautilus decibels; do
    printf '#!/bin/sh\nexit 0\n' > "$bin/$executable"
    chmod +x "$bin/$executable"
done
make_desktop org.mozilla.thunderbird_esr thunderbird 'x-scheme-handler/mailto;'
make_desktop io.github.kolunmi.Bazaar bazaar 'x-scheme-handler/appstream;application/vnd.flatpak.ref;application/vnd.flatpak'
# Relevant Flatpak declarations: Firefox claims canonical audio/flac;
# Audio Player claims audio/mpeg and the audio/x-flac alias instead.
make_desktop org.gnome.Decibels decibels 'audio/mpeg;audio/x-flac;audio/x-mp3;audio/x-mpeg;'
make_desktop org.mozilla.firefox firefox 'x-scheme-handler/mailto;audio/flac;'
make_desktop io.github.flattool.Warehouse warehouse 'application/vnd.flatpak.ref;application/vnd.flatpak;x-scheme-handler/appstream'
make_desktop org.gnome.FileRoller file-roller 'application/zip;application/x-7z-compressed;application/vnd.rar;application/x-tar'
make_desktop org.gnome.Nautilus nautilus 'application/zip;application/x-7z-compressed;application/vnd.rar;application/x-tar'

cat > "$apps/mimeinfo.cache" <<'EOF'
[MIME Cache]
x-scheme-handler/mailto=org.mozilla.firefox.desktop;
x-scheme-handler/appstream=io.github.flattool.Warehouse.desktop;
application/vnd.flatpak.ref=io.github.flattool.Warehouse.desktop;
application/vnd.flatpak=io.github.flattool.Warehouse.desktop;
audio/flac=org.mozilla.firefox.desktop;
audio/mpeg=org.gnome.Decibels.desktop;
audio/x-flac=org.gnome.Decibels.desktop;
application/zip=org.gnome.Nautilus.desktop;
application/x-7z-compressed=org.gnome.Nautilus.desktop;
application/vnd.rar=org.gnome.Nautilus.desktop;
application/x-tar=org.gnome.Nautilus.desktop;
EOF

run_gio_mime() {
    env -i PATH="$bin:/usr/bin:/bin" HOME="$work/home" LC_ALL=C \
        XDG_CONFIG_HOME="$config" XDG_CONFIG_DIRS="$system_config" \
        XDG_DATA_HOME="$work/data" XDG_DATA_DIRS="$data" \
        XDG_RUNTIME_DIR="$work/runtime" XDG_CURRENT_DESKTOP=GNOME \
        gio mime "$1"
}

expect_mime() {
    local mime=$1 desktop=$2 output default_line
    output=$(run_gio_mime "$mime")
    default_line=${output%%$'\n'*}
    # Only the first line reports the default; later lines list other handlers.
    # Match the exact desktop ID without depending on how GLib quotes the MIME type.
    [[ $default_line == *": $desktop" ]] ||
        fail "gio mime $mime default mismatch: $default_line"
}

expect_no_mime() {
    local mime=$1 output default_line
    output=$(run_gio_mime "$mime")
    default_line=${output%%$'\n'*}
    # run_gio_mime fixes the message locale; ignore the quoted MIME type.
    [[ $default_line == 'No default applications for '* ]] ||
        fail "gio mime $mime unexpectedly has a default: $default_line"
}

default_lines() {
    local mime output
    for mime in "$@"; do
        output=$(run_gio_mime "$mime")
        printf '%s=%s\n' "$mime" "${output%%$'\n'*}"
    done
}

# All-suggested-app case.
expect_mime x-scheme-handler/mailto org.mozilla.thunderbird_esr.desktop
expect_mime x-scheme-handler/appstream io.github.kolunmi.Bazaar.desktop
expect_mime application/vnd.flatpak.ref io.github.kolunmi.Bazaar.desktop
expect_mime application/vnd.flatpak io.github.kolunmi.Bazaar.desktop
expect_mime audio/flac org.gnome.Decibels.desktop
expect_mime audio/x-flac org.gnome.Decibels.desktop
expect_mime audio/mpeg org.gnome.Decibels.desktop
expect_mime application/zip org.gnome.FileRoller.desktop
expect_mime application/x-7z-compressed org.gnome.FileRoller.desktop
expect_mime application/vnd.rar org.gnome.FileRoller.desktop
expect_mime application/x-tar org.gnome.FileRoller.desktop
expect_no_mime application/vnd.flatpak.repo
pass 'GIO suggested-app defaults'

# A user choice has higher precedence.
cat > "$config/mimeapps.list" <<'EOF'
[Default Applications]
x-scheme-handler/mailto=org.mozilla.firefox.desktop
x-scheme-handler/appstream=io.github.flattool.Warehouse.desktop
application/vnd.flatpak.ref=io.github.flattool.Warehouse.desktop
application/vnd.flatpak=io.github.flattool.Warehouse.desktop
audio/flac=org.mozilla.firefox.desktop
application/zip=org.gnome.Nautilus.desktop
application/x-7z-compressed=org.gnome.Nautilus.desktop
application/vnd.rar=org.gnome.Nautilus.desktop
application/x-tar=org.gnome.Nautilus.desktop
EOF
expect_mime x-scheme-handler/mailto org.mozilla.firefox.desktop
expect_mime x-scheme-handler/appstream io.github.flattool.Warehouse.desktop
expect_mime application/vnd.flatpak.ref io.github.flattool.Warehouse.desktop
expect_mime application/vnd.flatpak io.github.flattool.Warehouse.desktop
expect_mime audio/flac org.mozilla.firefox.desktop
expect_mime application/zip org.gnome.Nautilus.desktop
pass 'GIO user choices override Snow defaults'

# Missing Audio Player must leave the previous fallbacks unchanged. Remove
# its desktop entry and cache registrations but keep Snow's system list.
rm -f "$config/mimeapps.list" "$apps/org.gnome.Decibels.desktop"
sed -i '/org\.gnome\.Decibels\.desktop/d' "$apps/mimeinfo.cache"
expect_mime audio/flac org.mozilla.firefox.desktop
expect_no_mime audio/x-flac
expect_no_mime audio/mpeg
fallback_with_list=$(default_lines audio/flac audio/x-flac audio/mpeg)
rm -f "$system_config/gnome-mimeapps.list"
fallback_without_list=$(default_lines audio/flac audio/x-flac audio/mpeg)
[[ $fallback_with_list == "$fallback_without_list" ]] ||
    fail 'Snow defaults change MIME fallback when Audio Player is absent'
pass 'GIO missing-Audio-Player fallbacks match the list-free behavior'

# Native/core-only fallthrough: remove every remaining suggested desktop
# entry; the system list and user MIME choice are already absent.
rm -f "$config/mimeapps.list" "$system_config/gnome-mimeapps.list"
rm -f "$apps/org.mozilla.thunderbird_esr.desktop" \
      "$apps/io.github.kolunmi.Bazaar.desktop" \
      "$apps/io.github.flattool.Warehouse.desktop" \
      "$apps/org.gnome.Decibels.desktop" \
      "$apps/org.gnome.FileRoller.desktop"
[[ ! -e $config/mimeapps.list ]] || fail 'native/core fixture unexpectedly has a user MIME choice'
[[ ! -e $system_config/gnome-mimeapps.list ]] || fail 'native/core fixture unexpectedly has the system MIME list'
cat > "$apps/mimeinfo.cache" <<'EOF'
[MIME Cache]
x-scheme-handler/mailto=org.mozilla.firefox.desktop;
application/zip=org.gnome.Nautilus.desktop;
application/x-7z-compressed=org.gnome.Nautilus.desktop;
application/vnd.rar=org.gnome.Nautilus.desktop;
application/x-tar=org.gnome.Nautilus.desktop;
EOF
expect_mime x-scheme-handler/mailto org.mozilla.firefox.desktop
expect_no_mime x-scheme-handler/appstream
expect_no_mime application/vnd.flatpak.ref
expect_no_mime application/vnd.flatpak
expect_mime application/zip org.gnome.Nautilus.desktop
expect_mime application/x-7z-compressed org.gnome.Nautilus.desktop
expect_mime application/vnd.rar org.gnome.Nautilus.desktop
expect_mime application/x-tar org.gnome.Nautilus.desktop
expect_no_mime application/vnd.flatpak.repo
pass 'GIO native/core fallback with no system list or user choice'

printf 'default-apps test passed\n'
