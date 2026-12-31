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
windows=application/x-msdownload
pe=application/vnd.microsoft.portable-executable
msi=application/x-msi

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
    fail 'app install help must not be a GNOME system default'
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
for executable in thunderbird firefox bazaar warehouse file-roller nautilus; do
    printf '#!/bin/sh\nexit 0\n' > "$bin/$executable"
    chmod +x "$bin/$executable"
done
make_desktop org.mozilla.thunderbird_esr thunderbird 'x-scheme-handler/mailto;'
make_desktop io.github.kolunmi.Bazaar bazaar 'x-scheme-handler/appstream;application/vnd.flatpak.ref;application/vnd.flatpak'
make_desktop org.mozilla.firefox firefox 'x-scheme-handler/mailto;'
make_desktop io.github.flattool.Warehouse warehouse 'application/vnd.flatpak.ref;application/vnd.flatpak;x-scheme-handler/appstream'
make_desktop org.gnome.FileRoller file-roller 'application/zip;application/x-7z-compressed;application/vnd.rar;application/x-tar'
make_desktop org.gnome.Nautilus nautilus 'application/zip;application/x-7z-compressed;application/vnd.rar;application/x-tar'

cat > "$apps/mimeinfo.cache" <<'EOF'
[MIME Cache]
x-scheme-handler/mailto=org.mozilla.firefox.desktop;
x-scheme-handler/appstream=io.github.flattool.Warehouse.desktop;
application/vnd.flatpak.ref=io.github.flattool.Warehouse.desktop;
application/vnd.flatpak=io.github.flattool.Warehouse.desktop;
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
        gio "$@"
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

# All-suggested-app case.
expect_mime x-scheme-handler/mailto org.mozilla.thunderbird_esr.desktop
expect_mime x-scheme-handler/appstream io.github.kolunmi.Bazaar.desktop
expect_mime application/vnd.flatpak.ref io.github.kolunmi.Bazaar.desktop
expect_mime application/vnd.flatpak io.github.kolunmi.Bazaar.desktop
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
application/zip=org.gnome.Nautilus.desktop
application/x-7z-compressed=org.gnome.Nautilus.desktop
application/vnd.rar=org.gnome.Nautilus.desktop
application/x-tar=org.gnome.Nautilus.desktop
EOF
expect_mime x-scheme-handler/mailto org.mozilla.firefox.desktop
expect_mime x-scheme-handler/appstream io.github.flattool.Warehouse.desktop
expect_mime application/vnd.flatpak.ref io.github.flattool.Warehouse.desktop
expect_mime application/vnd.flatpak io.github.flattool.Warehouse.desktop
expect_mime application/zip org.gnome.Nautilus.desktop
pass 'GIO user choices override Snow defaults'

# Native/core-only fallthrough: remove the system list and every suggested
# desktop entry, and leave no user MIME choice written.
rm -f "$config/mimeapps.list" "$system_config/gnome-mimeapps.list"
rm -f "$apps/org.mozilla.thunderbird_esr.desktop" \
      "$apps/io.github.kolunmi.Bazaar.desktop" \
      "$apps/io.github.flattool.Warehouse.desktop" \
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

# Model the Flatpak generator's output and run our own generator against it.
cp "$list" "$system_config/gnome-mimeapps.list"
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
cp "$shipped_help/"*.list "$help_apps/"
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
ln -s /usr/share/mime "$data/mime"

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
    if grep -Fq -- "$file" "$work/dialog"; then fail 'dialog received the download path'; fi
}
expect_help_for "$work/type 1.AppImage" "$type1"
expect_help_for "$work/type 2.AppImage" "$type2"
pass 'GIO opens help for both AppImage variants without other handlers'

# Model the disk-image defaults in Debian trixie gnome-session-common
# 48.0-1+deb13u1 and the mounter entry from gnome-disk-utility. GIO reaches
# the ISO parent for type 1 and the raw disk-image ancestor (via SquashFS)
# for type 2.
cat > "$apps/gnome-mimeapps.list" <<'EOF'
[Default Applications]
application/x-cd-image=gnome-disk-image-mounter.desktop;gnome-disk-image-writer.desktop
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
# Retain the real MIME claims relevant here (including the legacy alias),
# not the Flatpak commands, for File Roller, Bottles and Wine.
rm -f "$config/mimeapps.list" "$work/store"
sed -i 's/^exit 0$/exit 1/' "$bin/zenity"
roller_id=${roller%.desktop}
make_desktop "$roller_id" 'record-open roller' "application/zip;$deb;application/x-ms-dos-executable;" "$system_exports/applications"
make_desktop example.MsiHandler 'record-open msi' "$msi;"
make_desktop example.GenericExecutable 'record-open generic' 'application/x-executable;'
update-desktop-database "$apps"
update-desktop-database "$system_exports/applications"
cat > "$bin/record-open" <<EOF_RECORD
#!/bin/sh
printf '%s\n' "\$@" > "$work/opened.tmp"
mv "$work/opened.tmp" "$work/opened"
EOF_RECORD
chmod +x "$bin/record-open"

printf '!<arch>\ndebian-binary   0           0     0     100644  4         `\n2.0\n' > "$work/sample package.deb"
printf 'MZ' > "$work/sample parent.exe"
{ printf 'MZ'; head -c 62 /dev/zero; printf 'PE\0\0'; head -c 256 /dev/zero; } > "$work/--sample PE.EXE"
cp "$work/--sample PE.EXE" "$work/sample PE.dll"
printf '\320\317\021\340\241\261\032\341' > "$work/sample.msi"
test_deb="$work/sample package.deb"
test_exe="$work/sample parent.exe"
test_pe="$work/--sample PE.EXE"

grep -Fxq "Exec=$download_exec %u" "$shipped_help/$download" || fail 'wrong download desktop command'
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
    local file=$1 mime=$2 id=$3 log=$4 chosen=${5:-} i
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
        if grep -Fq -- "$file" "$work/dialog"; then fail 'dialog received the download path'; fi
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

# Wine 11.0's loader entry (exported as org.winehq.Wine.desktop by Flathub)
# claims the Windows parent alias. Its real command runs an EXE immediately.
# Give the stub the earlier user export path to test the Bottles allowlist,
# not just an association order that happens to pick Bottles first.
wine=org.winehq.Wine
bottles=com.usebottles.bottles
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
    expect_mime "$windows" "$roller"
    expect_mime "$pe" "$roller"
    data_dirs=$fallback_dirs
    expect_download_action "$test_deb" "$deb" "$download" dialog
    expect_download_action "$test_exe" "$windows" "$download" dialog
    expect_download_action "$test_pe" "$pe" "$download" dialog
    expect_download_action "$work/sample PE.dll" "$pe" "$download" opened roller
    expect_offered "$deb" "$roller"
    expect_offered "$windows" "$roller"
    expect_offered "$pe" "$roller"
    expect_mime application/zip "$roller"
    expect_download_action "$work/sample.msi" "$msi" example.MsiHandler.desktop opened msi
    pass "$suite defaults: DEB and EXE show help; File Roller stays offered and DLL, ZIP and MSI still open"

    make_desktop "$wine" 'record-open wine' 'application/x-ms-dos-executable;application/x-msi;application/x-ms-shortcut;application/x-bat;application/x-mswinurl;' "$user_exports/applications"
    update-desktop-database "$user_exports/applications"
    expect_offered "$windows" "$wine.desktop"
    expect_offered "$pe" "$wine.desktop"
    expect_download_action "$test_exe" "$windows" "$download" dialog
    expect_download_action "$test_pe" "$pe" "$download" dialog
    pass "$suite defaults: Wine stays offered but Snow does not hand an EXE to it"

    # Bottles 67.13 claims the parent alias, not the PE subtype. Exercise
    # both Flatpak installation scopes without writing any default for Bottles.
    for exports in "$system_exports" "$user_exports"; do
        make_desktop "$bottles" 'record-open bottles' "application/x-ms-dos-executable;$msi;" "$exports/applications"
        update-desktop-database "$exports/applications"
        expect_download_action "$test_exe" "$windows" "$download" opened bottles
        expect_download_action "$test_pe" "$pe" "$download" opened bottles
        expect_download_action "$test_deb" "$deb" "$download" dialog
        if [[ $exports == "$system_exports" ]]; then
            rm -f "$exports/applications/$bottles.desktop"
            update-desktop-database "$exports/applications"
        fi
    done
    make_desktop example.PackageViewer 'record-open package-viewer' "$deb;"
    update-desktop-database "$apps"
    expect_download_action "$test_deb" "$deb" "$download" opened package-viewer
    pass "$suite defaults: Bottles gets EXE even with Wine installed; a package viewer gets DEB"

    # Saved defaults bypass Snow's opener, including a parent selection for PE.
    run_gio mime "$deb" "$roller"
    run_gio mime "$windows" "$roller"
    expect_download_action "$test_deb" "$deb" "$roller" opened roller
    expect_download_action "$test_exe" "$windows" "$roller" opened roller
    expect_download_action "$test_pe" "$pe" "$roller" opened roller
    run_gio mime "$windows" "$wine.desktop"
    expect_download_action "$test_exe" "$windows" "$wine.desktop" opened wine
    expect_download_action "$test_pe" "$pe" "$wine.desktop" opened wine
    pass "$suite defaults: explicit user choices win over Snow and Bottles"

    rm -f "$config/mimeapps.list" "$apps/example.PackageViewer.desktop" \
        "$user_exports/applications/$wine.desktop" "$user_exports/applications/$bottles.desktop"
    update-desktop-database "$apps"
    update-desktop-database "$user_exports/applications"
done

printf 'default-apps test passed\n'
