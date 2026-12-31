#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Exercise the real Flatpak builder and discovery against a scratch image.
# No sandbox, root, apps, runtime downloads, or live settings required.
set -euo pipefail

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
chmod -R a-w "$install_dir"
# Point Flatpak at the candidate /usr and the two empty ordinary installations.
export FLATPAK_CONFIG_DIR="$work/config"
export FLATPAK_USER_DIR="$work/user" FLATPAK_SYSTEM_DIR="$work/system"
mkdir -p "$FLATPAK_CONFIG_DIR/installations.d"
sed "s|^Path=|Path=$work/image|" "$conf" > "$FLATPAK_CONFIG_DIR/installations.d/$install_id.conf"

arch=$(flatpak --default-arch)
[[ $(flatpak list --installation="$install_id" --columns=ref | sort) == \
    "org.gtk.Gtk3theme.Snow-light/$arch/3.22"$'\n'"org.gtk.Gtk3theme.Snow/$arch/3.22" ]]
for theme in Snow Snow-light; do
    loc=$(flatpak info --installation="$install_id" --show-location "org.gtk.Gtk3theme.$theme//3.22")
    [[ $loc == "$install_dir/"* ]]
    for variant in '' '-dark'; do
        # No host paths, theme copies, colour overrides or per-app settings.
        expected="@import url(\"resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained$variant.css\");"
        [[ $(tail -n +2 "$loc/files/gtk$variant.css") == "$expected" ]]
    done
done
[[ -z $(flatpak remotes --installation="$install_id" --columns=name) ]]
flatpak update --noninteractive --installation="$install_id"
echo "ok - two stock GTK 3 theme aliases in the read-only Snow installation"
