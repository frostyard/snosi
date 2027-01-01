#!/bin/bash
# Static and GIO fixtures for Snow's deployment-owned desktop defaults.
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tree="$root/shared/snow/tree"
list="$tree/etc/xdg/gnome-mimeapps.list"
help_id=org.frostyard.Snow.AppInstallHelp
help_exec=/usr/libexec/snow-app-install-help
help_data=/usr/share/snow/app-install-help
shipped_help="$tree$help_data/applications"
type1=application/x-iso9660-appimage
type2=application/vnd.appimage
download=org.frostyard.Snow.AppDownload.desktop
download_exec=/usr/libexec/snow-open-app-download
deb=application/vnd.debian.binary-package
windows_notice='This file is made for Windows, so Snow did not run it.'
windows_marker='WINDOWS-PAYLOAD-MARKER'

fail() { echo "default-apps-test: $*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }

[[ -f $list ]] || fail 'shared/snow/tree/etc/xdg/gnome-mimeapps.list is missing'
system_mimeapps="$tree/etc/xdg/mimeapps.list"
[[ ! -e $system_mimeapps && ! -L $system_mimeapps ]] ||
    fail 'Snow must not ship /etc/xdg/mimeapps.list; it would collide with desktop app sysexts'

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

# The shared /usr/share/applications/mimeapps.list path is reserved by
# sysext authors. The help fallback has its own XDG data directory.
collision=$(find "$tree" -name mimeapps.list ! -path "$shipped_help/mimeapps.list" -print -quit)
[[ -z $collision ]] || fail "Snow payload ships another mimeapps.list: $collision"
printf '[Added Associations]\n%s=%s.desktop;\n%s=%s.desktop;\n' "$type2" "$help_id" "$type1" "$help_id" |
    cmp -s - "$shipped_help/mimeapps.list" || fail 'help must add only the two AppImage associations, with no defaults'
if grep -Fq "$help_id.desktop" "$list"; then
    fail 'the AppImage fallback must not be a GNOME system default'
fi
[[ ! -e $tree/usr/share/applications/$help_id.desktop ]] ||
    fail 'app install help must not compete in the main applications directory'
grep -Eq '^ +python3-gi$' "$root/shared/packages/snow/mkosi.conf" ||
    fail 'both suites must ship Python GIO bindings for download handoff'
pass 'static default-app associations and shared-path guards'

command -v gio >/dev/null 2>&1 || fail 'gio is required (libglib2.0-bin)'
command -v update-desktop-database >/dev/null 2>&1 || fail 'update-desktop-database is required (desktop-file-utils)'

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
    local id=$1 exec=$2 mime=$3 dir=${4:-$apps}
    cat > "$dir/$id.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$id
Exec=$exec %u
MimeType=$mime
EOF
}
for executable in thunderbird firefox bazaar warehouse file-roller nautilus decibels other-browser; do
    printf '#!/bin/sh\nexit 0\n' > "$bin/$executable"
    chmod +x "$bin/$executable"
done
make_desktop org.mozilla.thunderbird_esr thunderbird 'x-scheme-handler/mailto;'
make_desktop io.github.kolunmi.Bazaar bazaar 'x-scheme-handler/appstream;application/vnd.flatpak.ref;application/vnd.flatpak'
# Relevant Flatpak declarations: Firefox claims canonical audio/flac;
# Audio Player claims audio/mpeg and the audio/x-flac alias instead.
make_desktop org.gnome.Decibels decibels 'audio/mpeg;audio/x-flac;audio/x-mp3;audio/x-mpeg;'
make_desktop org.mozilla.firefox firefox 'x-scheme-handler/mailto;audio/flac;x-scheme-handler/http;x-scheme-handler/https;'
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

data_dirs=$data
run_gio() {
    env -i PATH="$bin:/usr/bin:/bin" HOME="$work/home" LC_ALL=C \
        XDG_CONFIG_HOME="$config" XDG_CONFIG_DIRS="$system_config" \
        XDG_DATA_HOME="$work/data" XDG_DATA_DIRS="$data_dirs" \
        XDG_RUNTIME_DIR="$work/runtime" XDG_CURRENT_DESKTOP=GNOME \
        "${SNOW_TEST_GIO:-gio}" "$@"
}

expect_mime() {
    local mime=$1 desktop=$2 output default_line
    output=$(run_gio mime "$mime")
    default_line=${output%%$'\n'*}
    # Only the first line reports the default; later lines list other handlers.
    # Match the exact desktop ID without depending on how GLib quotes the MIME type.
    [[ $default_line == *": $desktop" ]] ||
        fail "gio mime $mime default mismatch: $default_line"
}

expect_no_mime() {
    local mime=$1 output default_line
    output=$(run_gio mime "$mime")
    default_line=${output%%$'\n'*}
    # run_gio fixes the message locale; ignore the quoted MIME type.
    [[ $default_line == 'No default applications for '* ]] ||
        fail "gio mime $mime unexpectedly has a default: $default_line"
}

default_lines() {
    local mime output
    for mime in "$@"; do
        output=$(run_gio mime "$mime") || fail "gio mime $mime failed"
        [[ -n $output ]] || fail "gio mime $mime returned no output"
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
x-scheme-handler/http=org.mozilla.firefox.desktop;
x-scheme-handler/https=org.mozilla.firefox.desktop;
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

cp "$list" "$system_config/gnome-mimeapps.list"
# With the Firefox fixture as the only web handler, check GIO's lookup
# with Snow's MIME defaults, then with a different browser chosen by the user.
expect_mime x-scheme-handler/http org.mozilla.firefox.desktop
expect_mime x-scheme-handler/https org.mozilla.firefox.desktop
pass 'GIO finds the Firefox web handler without a user choice'

# An explicit choice of another browser still wins over Firefox.
make_desktop org.example.Browser other-browser 'x-scheme-handler/http;x-scheme-handler/https;'
cat > "$config/mimeapps.list" <<'EOF'
[Default Applications]
x-scheme-handler/http=org.example.Browser.desktop
x-scheme-handler/https=org.example.Browser.desktop
EOF
expect_mime x-scheme-handler/http org.example.Browser.desktop
expect_mime x-scheme-handler/https org.example.Browser.desktop
pass 'GIO web links respect the user browser choice'
rm -f "$apps/org.example.Browser.desktop"
rm -f "$config/mimeapps.list"

# Model the Flatpak generator's output and run our own generator against it.
user_exports="$work/home/.local/share/flatpak/exports/share"
system_exports="$work/var/lib/flatpak/exports/share"
existing_dirs="$user_exports:$system_exports:$work/usr/local/share:$data"
generator="$tree/usr/lib/systemd/user-environment-generators/80-snow-app-install-help"
generated=$(XDG_DATA_DIRS="$existing_dirs" "$generator")
[[ $generated == "XDG_DATA_DIRS=$existing_dirs:$help_data" ]] ||
    fail 'app install help must follow native and Flatpak launchers'
[[ -z $(XDG_DATA_DIRS="${generated#*=}" "$generator") ]] || fail 'fallback path was added twice'
[[ $(env -u XDG_DATA_DIRS "$generator") == "XDG_DATA_DIRS=/usr/local/share:/usr/share:$help_data" ]] ||
    fail 'the generator must preserve the default XDG search paths'

# Use the shipped desktop entry and association list, relocating only the executable.
help_apps="$work$help_data/applications"
mkdir -p "$help_apps" "$user_exports/applications" "$system_exports/applications"
[[ -x $tree$help_exec ]] || fail 'app install help launcher is not executable'
grep -Fxq "Exec=$help_exec %f" "$shipped_help/$help_id.desktop" ||
    fail 'app install help does not launch the shipped helper'
sed "s|^Exec=$help_exec |Exec=$bin/snow-app-install-help |" \
    "$shipped_help/$help_id.desktop" > "$help_apps/$help_id.desktop"
cp "$shipped_help/mimeapps.list" "$help_apps/"
cp "$tree$help_exec" "$bin/"
fallback_dirs="${generated#*=}"
fallback_dirs="${fallback_dirs%:*}:$work$help_data"
data_dirs=$fallback_dirs

cat > "$bin/zenity" <<EOF_ZENITY
#!/bin/sh
printf '%s\n' "\$@" > "$work/dialog.tmp"
mv "$work/dialog.tmp" "$work/dialog"
exit 1
EOF_ZENITY
cat > "$bin/flatpak" <<EOF_FLATPAK
#!/bin/sh
printf '%s\n' "\$@" > "$work/store"
EOF_FLATPAK
chmod +x "$bin/zenity" "$bin/flatpak"

printf '\177ELF\002\001\001\000AI\001\000' > "$work/type 1.AppImage"
printf '\177ELF\002\001\001\000AI\002\000' > "$work/type 2.AppImage"
ln -s "${SNOW_TEST_MIME_DB:-/usr/share/mime}" "$data/mime"

expect_help_for() {
    local file=$1 mime=$2 i
    run_gio info -a standard::content-type "$file" | grep -Fx "  standard::content-type: $mime" >/dev/null ||
        fail "unexpected MIME type for $file"
    expect_mime "$mime" "$help_id.desktop"
    rm -f "$work/dialog"
    run_gio open "$file"
    for ((i = 0; i < 200; i++)); do
        [[ ! -s $work/dialog ]] || break
        sleep .01
    done
    [[ -s $work/dialog ]] || fail "GIO did not show the dialog for $file"
    grep -Fxq -- '--ok-label=Open App Store' "$work/dialog" || fail "no store button for $file"
    grep -Fq -- 'This window does not install or run the file.' "$work/dialog" ||
        fail "help lost its original text for $file"
    if grep -Fq -- "$file" "$work/dialog"; then fail 'dialog received the download path'; fi
    if grep -Fq -- "$windows_notice" "$work/dialog"; then
        fail "AppImage help wrongly claims the file is for Windows: $file"
    fi
}
expect_help_for "$work/type 1.AppImage" "$type1"
expect_help_for "$work/type 2.AppImage" "$type2"
pass 'GIO opens help for both AppImage variants without other handlers'

# Model the disk-image defaults in Debian gnome-session-common's
# /usr/share/applications/gnome-mimeapps.list and the mounter entry from
# gnome-disk-utility. GIO reaches the ISO parent for type 1 and the raw
# disk-image ancestor (via SquashFS) for type 2.
cat > "$apps/gnome-mimeapps.list" <<'EOF'
[Default Applications]
application/x-cd-image=gnome-disk-image-mounter.desktop
application/x-raw-disk-image=gnome-disk-image-mounter.desktop;gnome-disk-image-writer.desktop
EOF
mounter=gnome-disk-image-mounter
make_desktop "$mounter" nautilus 'application/x-cd-image;application/x-raw-disk-image;'
update-desktop-database "$apps"

# Also include File Roller's Flathub export with its ISO association.
roller=org.gnome.FileRoller.desktop
sed "s|^Exec=/usr/bin/flatpak |Exec=$bin/flatpak |" \
    "$root/test/fixtures/snow-appimage/$roller" > "$system_exports/applications/$roller"
update-desktop-database "$system_exports/applications"
[[ ! -e $config/mimeapps.list ]] || fail 'stock fixture unexpectedly has a user choice'
data_dirs=$existing_dirs
expect_mime "$type1" "$mounter.desktop"
expect_mime "$type2" "$mounter.desktop"
expect_mime application/x-cd-image "$mounter.desktop"
data_dirs=$fallback_dirs
expect_help_for "$work/type 1.AppImage" "$type1"
expect_help_for "$work/type 2.AppImage" "$type2"
expect_mime application/x-cd-image "$mounter.desktop"
pass 'GIO stock fixture: AppImages switch from Disk Image Mounter to help; ISOs still use the mounter'

# Gear Lever's Flathub desktop entry claims the exact type-2 MIME type.
gear=it.mijorus.gearlever
for exports in "$system_exports" "$user_exports"; do
    make_desktop "$gear" nautilus "$type2;" "$exports/applications"
    update-desktop-database "$exports/applications"
    data_dirs=$existing_dirs
    expect_mime "$type2" "$gear.desktop"
    data_dirs=$fallback_dirs
    expect_mime "$type1" "$help_id.desktop"
    expect_mime "$type2" "$gear.desktop"
    if [[ $exports == "$system_exports" ]]; then
        rm -f "$exports/applications/$gear.desktop"
        update-desktop-database "$exports/applications"
    fi
done
pass 'GIO keeps type 1 on help and type 2 on Gear Lever in both Flatpak install scopes'

# A native tool with an exact type-1 association also outranks help.
make_desktop example.AppImageHandler nautilus "$type1;"
update-desktop-database "$apps"
expect_mime "$type1" example.AppImageHandler.desktop
rm -f "$apps/example.AppImageHandler.desktop"
update-desktop-database "$apps"
pass 'GIO preserves an exact native association for type-1 AppImages'

# Test cancel and accept synchronously. A filename must not reach Bazaar even
# when it looks like a command-line option or contains shell syntax.
PATH="$bin:$PATH" "$bin/snow-app-install-help" '--command=$(false).AppImage'
[[ ! -e $work/store ]] || fail 'closing app install help launched the App Store'
sed -i 's/^exit 1$/exit 0/' "$bin/zenity"
PATH="$bin:$PATH" "$bin/snow-app-install-help" '--command=$(false).AppImage'
printf 'run\nio.github.kolunmi.Bazaar\n' | cmp -s - "$work/store" || fail 'store button did not launch only Bazaar'
pass 'closing the dialog does not open the store; accepting opens only Bazaar'

# A saved choice wins even if the selected handler claims only a parent
# type, as File Roller does. It also wins over installed Gear Lever.
run_gio mime "$type1" "$roller"
expect_mime "$type1" "$roller"
make_desktop example.CustomHandler nautilus "$type2;"
run_gio mime "$type2" example.CustomHandler.desktop
expect_mime "$type2" example.CustomHandler.desktop
pass 'GIO preserves user-selected handlers for both AppImage variants'

# Exercise actual GIO activation with inert files and desktop entry commands.
# Keep File Roller's relevant MIME claims, but replace its command with a stub.
rm -f "$config/mimeapps.list" "$work/store"
sed -i 's/^exit 0$/exit 1/' "$bin/zenity"
roller_id=${roller%.desktop}
make_desktop "$roller_id" 'record-open roller' "application/zip;$deb;application/x-ms-dos-executable;" "$system_exports/applications"
update-desktop-database "$apps"
update-desktop-database "$system_exports/applications"
cat > "$bin/record-open" <<EOF_RECORD
#!/bin/sh
printf '%s\n' "\$@" > "$work/opened.tmp"
printf '%s\n' "\${XDG_ACTIVATION_TOKEN-}" "\${DESKTOP_STARTUP_ID-}" > "$work/exec-startup"
mv "$work/opened.tmp" "$work/opened"
EOF_RECORD
chmod +x "$bin/record-open"

printf '!<arch>\ndebian-binary   0           0     0     100644  4         `\n2.0\n' > "$work/sample package.deb"
test_deb="$work/sample package.deb"

grep -Fxq "Exec=$download_exec %u" "$shipped_help/$download" || fail 'wrong download desktop command'
grep -Fxq "MimeType=$deb;application/x-msdownload;application/x-bat;application/x-ms-shortcut;application/x-mswinurl;" \
    "$shipped_help/$download" || fail 'download opener must claim only DEB and the supported Windows types'
sed "s|^Exec=$download_exec |Exec=$bin/snow-open-app-download |" \
    "$shipped_help/$download" > "$help_apps/$download"
sed "s|/usr/libexec/snow-app-install-help|$bin/snow-app-install-help|" \
    "$tree$download_exec" > "$bin/snow-open-app-download"
chmod +x "$bin/snow-open-app-download"
# The shipped help directory has no mimeinfo.cache; exercise it as installed.

expect_offered() {
    local mime=$1 desktop=$2 output
    output=$(run_gio mime "$mime")
    grep -Fxq $'\t'"$desktop" <<< "$output" || fail "$desktop not offered for $mime"
}

expect_download_action() {
    local file=$1 mime=$2 id=$3 log=$4 chosen=${5:-} windows=${6:-no} i
    run_gio info -a standard::content-type "$file" | grep -Fx "  standard::content-type: $mime" >/dev/null ||
        fail "unexpected MIME type for $file"
    expect_mime "$mime" "$id"
    rm -f "$work/dialog" "$work/opened"
    run_gio open "$file"
    for ((i = 0; i < 200; i++)); do
        [[ ! -s $work/$log ]] || break
        sleep .01
    done
    [[ -s $work/$log ]] || fail "GIO did not produce $log for $file"
    if [[ $log == dialog ]]; then
        grep -Fxq -- '--ok-label=Open App Store' "$work/dialog" || fail 'download help has no store button'
        grep -Fq -- 'This window does not install or run the file.' "$work/dialog" ||
            fail 'download help lost its original text'
        if grep -Fq -- "$file" "$work/dialog"; then fail 'dialog received the download path'; fi
        if grep -Fq -- "$windows_marker" "$work/dialog"; then fail 'dialog received the file contents'; fi
        if [[ $windows == yes ]]; then
            grep -Fq -- "$windows_notice" "$work/dialog" ||
                fail "Windows help did not explain why Snow did not run $file"
        elif grep -Fq -- "$windows_notice" "$work/dialog"; then
            fail "help wrongly says Snow did not run a Windows file for $file"
        fi
        [[ ! -e $work/opened && ! -e $work/store ]] || fail 'help launched a handler or the store'
    else
        [[ $(head -n 1 "$work/opened") == "$chosen" ]] || fail "wrong handler received $file"
        # GIO supplies a local path or the corresponding file URI to %u.
        local uri="file://${file// /%20}"
        grep -Fxq -- "$file" "$work/opened" || grep -Fxq -- "$uri" "$work/opened" ||
            fail "handler did not receive the original file: $file"
        [[ ! -e $work/dialog ]] || fail 'handoff unexpectedly showed the help window'
    fi
}

for suite in trixie forky; do
    # The relevant defaults verbatim from /usr/share/applications/gnome-mimeapps.list
    # in gnome-session-common (trixie 48.0-1+deb13u1, forky 51.0-2).
    # GIO resolves x-deb and x-ms-dos-executable to the canonical MIME types.
    if [[ $suite == trixie ]]; then
        cat > "$apps/gnome-mimeapps.list" <<'EOF'
[Default Applications]
application/x-deb=gnome-software-local-file-packagekit.desktop;org.gnome.FileRoller.desktop
EOF
    else
        cat > "$apps/gnome-mimeapps.list" <<'EOF'
[Default Applications]
application/vnd.debian.binary-package=gnome-software-local-file-packagekit.desktop;org.gnome.FileRoller.desktop;
application/x-deb=gnome-software-local-file-packagekit.desktop;org.gnome.FileRoller.desktop;
application/x-ms-dos-executable=org.gnome.FileRoller.desktop;
EOF
    fi
    data_dirs=$existing_dirs
    expect_mime "$deb" "$roller"
    data_dirs=$fallback_dirs
    expect_download_action "$test_deb" "$deb" "$download" dialog
    expect_offered "$deb" "$roller"
    expect_mime application/zip "$roller"
    pass "$suite defaults: DEB opens help; File Roller stays offered and remains the ZIP default"

    # A registered exact-type handler need not be explicitly set as default.
    # Use one installation at a time so each scope has to work on its own.
    for viewer_dir in "$apps" "$system_exports/applications" "$user_exports/applications"; do
        make_desktop example.PackageViewer 'record-open package-viewer' "$deb;" "$viewer_dir"
        update-desktop-database "$viewer_dir"
        [[ ! -e $config/mimeapps.list ]] || fail 'package viewer fixture unexpectedly has a user choice'
        expect_download_action "$test_deb" "$deb" "$download" opened package-viewer

        # A saved choice of File Roller bypasses the opener even while the
        # package viewer is installed.
        run_gio mime "$deb" "$roller"
        expect_download_action "$test_deb" "$deb" "$roller" opened roller
        rm -f "$config/mimeapps.list" "$viewer_dir/example.PackageViewer.desktop"
        update-desktop-database "$viewer_dir"
    done
    pass "$suite defaults: installed package viewers receive the DEB; a saved choice bypasses the opener"
done

# Cold D-Bus activation must deliver the URI before the opener exits.
viewer=example.ArchiveViewer
make_desktop "$viewer" /usr/bin/false "$deb;"
printf 'DBusActivatable=true\nStartupNotify=true\n' >> "$apps/$viewer.desktop"
update-desktop-database "$apps"
services="$work/data/dbus-1/services"
mkdir -p "$services"
cat > "$services/$viewer.service" <<EOF_SERVICE
[D-BUS Service]
Name=$viewer
Exec=/usr/bin/python3 "$bin/dbus-viewer.py" $viewer
EOF_SERVICE
cat > "$bin/dbus-viewer.py" <<'EOF_VIEWER'
import os
from pathlib import Path
import sys

from gi.repository import Gio


class Viewer(Gio.Application):
    def do_before_emit(self, data):
        self.platform_data = data.unpack()

    def do_open(self, files, count, hint):
        result = Path(os.environ["XDG_RUNTIME_DIR"], "dbus-open")
        pending = result.with_suffix(".tmp")
        pending.write_text("\n".join((files[0].get_uri(),
                                      self.platform_data.get("activation-token", ""),
                                      self.platform_data.get("desktop-startup-id", ""))) + "\n")
        pending.replace(result)
        self.quit()


app = Viewer(application_id=sys.argv[1],
             flags=Gio.ApplicationFlags.HANDLES_OPEN | Gio.ApplicationFlags.IS_SERVICE)
app.run(None)
EOF_VIEWER

with_fresh_bus() {
    env -i PATH="$bin:/usr/bin:/bin" HOME="$work/home" LC_ALL=C \
        XDG_CONFIG_HOME="$config" XDG_CONFIG_DIRS="$system_config" \
        XDG_DATA_HOME="$work/data" XDG_DATA_DIRS="$data_dirs" \
        XDG_RUNTIME_DIR="$work/runtime" XDG_CURRENT_DESKTOP=GNOME \
        dbus-run-session -- timeout 10 "$@"
}
rm -f "$work/dialog"
with_fresh_bus env DESKTOP_STARTUP_ID=fixture-startup "$bin/snow-open-app-download" "$test_deb" ||
    fail 'cold D-Bus launch did not finish'
printf '%s\n' "file://${test_deb// /%20}" fixture-startup fixture-startup | cmp -s - "$work/runtime/dbus-open" ||
    fail 'cold D-Bus handler did not receive the original DEB URI and startup metadata'
[[ ! -e $work/dialog ]] || fail 'D-Bus handoff unexpectedly showed the help window'

rm "$services/$viewer.service"
with_fresh_bus "$bin/snow-open-app-download" "$test_deb" || fail 'failed D-Bus launch did not finish'
grep -Fxq -- '--ok-label=Open App Store' "$work/dialog" || fail 'failed D-Bus launch did not show help'
rm "$apps/$viewer.desktop"
update-desktop-database "$apps"
pass 'GIO delivers the DEB to a cold D-Bus app and shows help if activation fails'

# The package XML from shared-mime-info 2.4-5+b2 (Trixie) and 2.4-5+b3
# (Forky) gives these same types. Override the fixture's MIME database with
# SNOW_TEST_MIME_DB to rerun against an extracted suite database.
windows=application/x-msdownload
pe=application/vnd.microsoft.portable-executable
dos=application/x-dosexec
ne=application/x-ms-ne-executable
msi=application/x-msi
lnk=application/x-ms-shortcut
bat=application/x-bat
url=application/x-mswinurl
samples="$work/windows"
mkdir -p "$samples" "$work/data/applications"
printf 'MZ' > "$samples/mz"
{ printf 'MZ'; head -c 62 /dev/zero; } > "$samples/dos"
{ cat "$samples/dos"; printf 'NE'; head -c 256 /dev/zero; } > "$samples/ne"
{ cat "$samples/dos"; printf 'PE\0\0'; head -c 256 /dev/zero; printf '%s' "$windows_marker"; } > "$samples/pe"
for format in mz dos ne pe; do
    for ext in exe scr com; do cp "$samples/$format" "$samples/$format.$ext"; done
done
for ext in dll sys efi; do cp "$samples/pe" "$samples/pe.$ext"; done
printf '\r\n' > "$samples/sample.bat"
printf '[InternetShortcut]\r\n' > "$samples/sample.url"
printf '\x4c\0\0\0\x01\x14\x02\0\0\0\0\0\xc0\0\0\0\0\0\0\x46' > "$samples/sample.lnk"
printf '\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1' > "$samples/sample.msi"
printf '\0\xff' > "$samples/unrecognized.com"
printf 'plain text\n' > "$samples/sample.txt"

# A file's extension alone is neither a complete test nor the routing policy.
# DOS with .scr matches the parent glob rather than DOS magic in GIO.
windows_rows() {
    local suffix
    for suffix in '' .exe .scr .com; do
        printf 'mz%s %s\npe%s %s\nne%s %s\n' "$suffix" "$windows" "$suffix" "$pe" "$suffix" "$ne"
        if [[ $suffix == .scr ]]; then
            printf 'dos%s %s\n' "$suffix" "$windows"
        else
            printf 'dos%s %s\n' "$suffix" "$dos"
        fi
    done
    printf 'pe.dll %s\npe.sys %s\npe.efi %s\n' "$pe" "$pe" "$pe"
    printf 'sample.lnk %s\nsample.bat %s\nsample.url %s\n' "$lnk" "$bat" "$url"
}

# Relevant package declarations, copied without changing any MIME claims:
# wine.desktop from Debian wine 10.0~repack-6 and 12.0~rc3~repack-1 (both
# provide it as an example); Wine 11.0 loader registered as org.winehq.Wine
# by the Flathub manifest; and the Bottles 67.13 desktop template.
wine_types='application/x-ms-dos-executable;application/x-msi;application/x-ms-shortcut;application/x-bat;application/x-mswinurl'
bottles_types='x-scheme-handler/bottles;x-scheme-handler/ms-appx-web;application/x-ms-dos-executable;application/x-msi;application/x-ms-shortcut;application/x-wine-extension-msp;'
bottles=com.usebottles.bottles.desktop

expect_content_type() {
    run_gio info -a standard::content-type "$1" | grep -Fx "  standard::content-type: $2" >/dev/null ||
        fail "unexpected MIME type for $1 (expected $2)"
}

text_editor=org.gnome.TextEditor.desktop
alternate_editor=example.TextEditor.desktop
editor_dir="$system_exports/applications"
for suite in trixie forky; do
    # Relevant gnome-session-common default lines verbatim. Snow's core
    # Text Editor Flatpak exports a text/plain association.
    if [[ $suite == trixie ]]; then
        cat > "$apps/gnome-mimeapps.list" <<'EOF'
[Default Applications]
text/plain=org.gnome.TextEditor.desktop;org.gnome.gedit.desktop
EOF
    else
        cat > "$apps/gnome-mimeapps.list" <<'EOF'
[Default Applications]
text/plain=org.gnome.TextEditor.desktop;org.gnome.gedit.desktop;
application/x-ms-dos-executable=org.gnome.FileRoller.desktop;
EOF
    fi
    make_desktop "${text_editor%.desktop}" 'record-open text-editor' 'text/plain;' "$editor_dir"
    update-desktop-database "$editor_dir"
    expect_mime text/plain "$text_editor"

    for wine_dir in '' "$apps" "$work/data/applications" "$user_exports/applications" "$system_exports/applications"; do
        wine=wine.desktop
        if [[ -n $wine_dir ]]; then
            [[ $wine_dir == "$work/data/applications" || $wine_dir == "$apps" ]] || wine=org.winehq.Wine.desktop
            make_desktop "${wine%.desktop}" 'record-open wine' "$wine_types" "$wine_dir"
            update-desktop-database "$wine_dir"
        fi
        # First reproduce the base GIO defaults without the Snow override.
        grep -Ev "^($windows|$bat|$lnk|$url)=" "$list" > "$system_config/gnome-mimeapps.list"
        while read -r name mime; do
            expect_content_type "$samples/$name" "$mime"
            case $mime in
                "$bat"|"$url")
                    if [[ -n $wine_dir ]]; then expect_mime "$mime" "$wine"; else expect_mime "$mime" "$text_editor"; fi
                    ;;
                "$lnk")
                    if [[ -n $wine_dir ]]; then expect_mime "$mime" "$wine"; else expect_no_mime "$mime"; fi
                    ;;
                *)
                    if [[ $suite == trixie && ( $wine_dir == "$work/data/applications" || $wine_dir == "$user_exports/applications" ) ]]; then
                        expect_mime "$mime" "$wine"
                    else
                        expect_mime "$mime" "$roller"
                    fi
                    ;;
            esac
        done < <(windows_rows)
        expect_content_type "$samples/sample.msi" "$msi"
        before=$(default_lines "$deb" "$msi" application/zip text/plain application/octet-stream)

        cp "$list" "$system_config/gnome-mimeapps.list"
        while read -r name mime; do
            case $mime in
                "$bat"|"$url") expect_download_action "$samples/$name" "$mime" "$download" opened text-editor ;;
                *) expect_download_action "$samples/$name" "$mime" "$download" dialog "" yes ;;
            esac
            if [[ -n $wine_dir ]]; then expect_offered "$mime" "$wine"; fi
            case $mime in
                "$windows"|"$pe"|"$dos"|"$ne") expect_offered "$mime" "$roller" ;;
            esac
        done < <(windows_rows)
        [[ $(default_lines "$deb" "$msi" application/zip text/plain application/octet-stream) == "$before" ]] ||
            fail 'Windows associations change MSI or non-Windows defaults'
        expect_content_type "$samples/unrecognized.com" application/octet-stream
        expect_content_type "$samples/sample.txt" text/plain
        expect_no_mime application/octet-stream

        if [[ -n $wine_dir ]]; then
            expect_download_action "$samples/sample.msi" "$msi" "$wine" opened wine
            # Open With launches the chosen desktop entry directly. It does
            # not pass through Snow's opener or persist a default.
            rm -f "$work/dialog" "$work/opened"
            run_gio launch "$wine_dir/$wine" "$samples/pe.exe"
            for ((i = 0; i < 200; i++)); do
                [[ ! -s $work/opened ]] || break
                sleep .01
            done
            printf 'wine\n%s\n' "$samples/pe.exe" | cmp -s - "$work/opened" || fail 'Open With did not deliver the EXE'
            [[ ! -e $work/dialog ]] || fail 'Open With showed the help window'
            expect_mime "$pe" "$download"

            # A saved choice on the parent still wins for all executable
            # subtypes. Do not set subtype defaults in the image.
            for chosen in "$wine" "$roller"; do
                run_gio mime "$windows" "$chosen"
                if [[ $chosen == "$wine" ]]; then label=wine; else label=roller; fi
                while read -r name mime; do
                    case $mime in
                        "$windows"|"$pe"|"$dos"|"$ne")
                            expect_download_action "$samples/$name" "$mime" "$chosen" opened "$label" ;;
                    esac
                done < <(windows_rows)
                rm -f "$config/mimeapps.list"
            done
            run_gio mime "$pe" "$roller"
            expect_download_action "$samples/pe.exe" "$pe" "$roller" opened roller
            rm -f "$config/mimeapps.list"
            rm "$wine_dir/$wine"
            update-desktop-database "$wine_dir"
        fi
    done

    for bottles_dir in "$user_exports/applications" "$system_exports/applications"; do
        make_desktop "${bottles%.desktop}" 'record-open bottles' "$bottles_types" "$bottles_dir"
        update-desktop-database "$bottles_dir"
        while read -r name mime; do
            case $mime in
                "$bat"|"$url") expect_download_action "$samples/$name" "$mime" "$download" opened text-editor ;;
                *) expect_download_action "$samples/$name" "$mime" "$download" opened bottles ;;
            esac
        done < <(windows_rows)
        expect_download_action "$samples/sample.msi" "$msi" "$bottles" opened bottles
        rm "$bottles_dir/$bottles"
        update-desktop-database "$bottles_dir"
    done
    # The current Bottles entry does not claim either text subtype. Model a
    # version that does, and prove that the exact claim beats the text default.
    make_desktop "${bottles%.desktop}" 'record-open bottles' "$bottles_types$bat;$url;" "$user_exports/applications"
    update-desktop-database "$user_exports/applications"
    make_desktop "${alternate_editor%.desktop}" 'record-open alternate-editor' 'text/plain;' "$apps"
    update-desktop-database "$apps"
    for ext in bat url; do
        mime=${!ext}
        expect_download_action "$samples/sample.$ext" "$mime" "$download" opened bottles
        run_gio mime "$mime" "$text_editor"
        expect_download_action "$samples/sample.$ext" "$mime" "$text_editor" opened text-editor
        rm -f "$config/mimeapps.list"
    done
    rm "$user_exports/applications/$bottles"
    update-desktop-database "$user_exports/applications"

    run_gio mime text/plain "$alternate_editor"
    expect_download_action "$samples/sample.bat" "$bat" "$download" opened alternate-editor
    expect_download_action "$samples/sample.url" "$url" "$download" opened alternate-editor
    rm -f "$config/mimeapps.list" "$apps/$alternate_editor" "$editor_dir/$text_editor"
    update-desktop-database "$apps"
    update-desktop-database "$editor_dir"
    expect_no_mime text/plain
    # These text files reach help only because no text app is available; the
    # window must not say Snow did not run them as Windows programs.
    expect_download_action "$samples/sample.bat" "$bat" "$download" dialog
    expect_download_action "$samples/sample.url" "$url" "$download" dialog
    pass "$suite Windows defaults: text editor fallback, help, saved choices, Bottles handoff, unchanged MSI"
done

# Exercise the real desktop entry with a synthetic Files launch context.
# GLib must put both values into the opener's Exec environment, then into
# Open platform data for the already-running D-Bus editor.
cat > "$bin/launch-as-files.py" <<'EOF_LAUNCH'
import sys

from gi.repository import Gio


class FilesContext(Gio.AppLaunchContext):
    def do_get_startup_notify_id(self, info, files):
        return "fixture-wayland-token"


file = Gio.File.new_for_path(sys.argv[1])
Gio.AppInfo.launch_default_for_uri(file.get_uri(), FilesContext())
EOF_LAUNCH
make_desktop "${text_editor%.desktop}" /usr/bin/false 'text/plain;' "$editor_dir"
printf 'DBusActivatable=true\nStartupNotify=true\n' >> "$editor_dir/$text_editor"
update-desktop-database "$editor_dir"
cat > "$services/${text_editor%.desktop}.service" <<EOF_SERVICE
[D-BUS Service]
Name=${text_editor%.desktop}
Exec=/usr/bin/python3 "$bin/dbus-viewer.py" ${text_editor%.desktop}
EOF_SERVICE
for ext in bat url; do
    rm -f "$work/runtime/dbus-open" "$work/dialog"
    with_fresh_bus bash -ec '
        gdbus wait --session --timeout=5 --activate="$1" "$1"
        /usr/bin/python3 "$2" "$3"
        until [[ -f $4 ]]; do sleep .01; done
    ' bash "${text_editor%.desktop}" "$bin/launch-as-files.py" "$samples/sample.$ext" "$work/runtime/dbus-open" ||
        fail "warm D-Bus editor did not open .$ext"
    printf '%s\n' "file://$samples/sample.$ext" fixture-wayland-token fixture-wayland-token |
        cmp -s - "$work/runtime/dbus-open" || fail "warm D-Bus editor lost the .$ext URI or activation metadata"
    [[ ! -e $work/dialog ]] || fail 'warm D-Bus handoff unexpectedly showed help'
done
pass 'GIO forwards both activation fields to the already-running D-Bus editor'

# Bottles uses Exec rather than D-Bus activation. Its child process must
# keep the environment supplied by Files instead of getting a new token.
make_desktop "${bottles%.desktop}" 'record-open bottles' "$bottles_types" "$user_exports/applications"
printf 'StartupNotify=true\n' >> "$user_exports/applications/$bottles"
update-desktop-database "$user_exports/applications"
rm -f "$work/exec-startup" "$work/opened"
with_fresh_bus bash -ec '
    /usr/bin/python3 "$1" "$2"
    until [[ -f $3 ]]; do sleep .01; done
' bash "$bin/launch-as-files.py" "$samples/pe.exe" "$work/opened" || fail 'Bottles Exec did not finish'
printf '%s\n' fixture-wayland-token fixture-wayland-token | cmp -s - "$work/exec-startup" ||
    fail 'Bottles Exec lost activation metadata'
[[ $(head -n 1 "$work/opened") == bottles ]] || fail 'wrong handoff in Bottles activation fixture'
pass 'GIO preserves both activation variables for Bottles Exec'

printf 'default-apps test passed\n'
