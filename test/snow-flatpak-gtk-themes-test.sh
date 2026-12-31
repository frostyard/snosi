#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Exercise the real Flatpak builder and discovery against a scratch image.
# Run as root to build a root-owned fixture and verify it as another UID.
# No sandbox, apps, runtime downloads, or live settings required.
set -euo pipefail
umask 022

if (( EUID != 0 )); then
    echo "Run as root, or with UID 0 and nobody mapped in a user namespace." >&2
    exit 1
fi

cd -- "$(dirname -- "$0")/.."
script=shared/snow/scripts/postinstall/flatpak-gtk-themes.postinst.chroot
conf=shared/snow/tree/etc/flatpak/installations.d/snow-gtk-themes.conf
install_id=snow-gtk-themes
install_path=/usr/share/snow/flatpak-gtk-themes
image_hook="PostInstallationScripts=%D/$script"
grep -Fxq "$image_hook" shared/composition/snow/mkosi.conf
[[ $(grep -rlFx "$image_hook" shared mkosi.profiles mkosi.images) == shared/composition/snow/mkosi.conf ]]
composition='Include=%D/shared/composition/snow/mkosi.conf'
[[ $(grep -rlFx "$composition" mkosi.profiles | sort) == $'mkosi.profiles/snow/mkosi.conf\nmkosi.profiles/snowfield/mkosi.conf' ]]
grep -Fxq "Path=$install_path" "$conf"
grep -Fxq 'Priority=-100' "$conf"

work=$(mktemp -d)
trap 'chmod -R u+w "$work"; rm -rf -- "$work"' EXIT
DESTDIR="$work/image" SRCDIR="$PWD" "$script"
install_dir="$work/image$install_path"
[[ $(stat -c %a "$install_dir") == 755 ]]
chmod 0755 "$work"
chmod -R a-w "$install_dir"
# All Flatpak reads below must work without the image owner's privileges.
install -d -m 0700 -o nobody "$work/home"
reader=(setpriv --reuid=nobody --regid="$(id -g nobody)" --clear-groups env HOME="$work/home")
export XDG_DATA_HOME="$work/home/.local/share" XDG_CONFIG_HOME="$work/home/.config" XDG_CACHE_HOME="$work/home/.cache"
# Point Flatpak at the candidate /usr and the two empty ordinary installations.
export FLATPAK_CONFIG_DIR="$work/config"
export FLATPAK_USER_DIR="$work/home/flatpak" FLATPAK_SYSTEM_DIR="$work/system" FLATPAK_DATA_DIR="$work/data"
mkdir -p "$FLATPAK_CONFIG_DIR/installations.d"
sed "s|^Path=|Path=$work/image|" "$conf" > "$FLATPAK_CONFIG_DIR/installations.d/$install_id.conf"

arch=$(flatpak --default-arch)
ref_a="org.gtk.Gtk3theme.Snow/$arch/3.22"
ref_b="org.gtk.Gtk3theme.Snow-light/$arch/3.22"
refs() {
    "${reader[@]}" flatpak list --installation="$install_id" --columns=ref | LC_ALL=C sort
}
expected_refs="$ref_b"$'\n'"$ref_a"
[[ $(refs) == "$expected_refs" ]]
"${reader[@]}" test ! -w "$install_dir"
for theme in Snow Snow-light; do
    loc=$("${reader[@]}" flatpak info --installation="$install_id" --show-location "org.gtk.Gtk3theme.$theme//3.22")
    [[ $loc == "$install_dir/"* ]]
    for variant in '' '-dark'; do
        # No host paths, theme copies, colour overrides or per-app settings.
        expected="@import url(\"resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained$variant.css\");"
        [[ $("${reader[@]}" tail -n +2 "$loc/files/gtk$variant.css") == "$expected" ]]
    done
done
[[ -z $("${reader[@]}" flatpak remotes --installation="$install_id" --columns=name) ]]
"${reader[@]}" flatpak update --noninteractive --installation="$install_id"
"${reader[@]}" flatpak uninstall --unused --noninteractive --installation="$install_id"
# Require the exact refs to be pinned, not merely an exit code from cleanup.
pins=$("${reader[@]}" flatpak pin --installation="$install_id" | sed 's/^ *//' | LC_ALL=C sort)
[[ $pins == "runtime/$ref_b"$'\n'"runtime/$ref_a" ]]
[[ $(refs) == "$expected_refs" ]]
echo "ok - two readable, pinned GTK 3 theme aliases in the read-only Snow installation"
