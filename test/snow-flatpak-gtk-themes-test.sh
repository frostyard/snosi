#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Offline tmpfiles and real Flatpak transactions in disposable installations.
# --sandbox also runs an offline probe app (requires cc and working bwrap).
set -euo pipefail
umask 022
export LC_ALL=C

cd -- "$(dirname -- "$0")/.."
(( EUID == 0 )) || { echo "Run as root or in a user namespace as UID 0." >&2; exit 1; }
arch=$(flatpak --default-arch)
[[ $arch == x86_64 ]] || { echo "Run on the Snow image architecture (x86_64)." >&2; exit 1; }
tree=shared/snow/tree
rules="$PWD/$tree/usr/lib/tmpfiles.d/snow-flatpak-gtk-themes.conf"
payload=/usr/share/snow/flatpak-gtk-themes
extpath=/var/lib/flatpak/extension
composition='Include=%D/shared/composition/snow/mkosi.conf'
[[ $(grep -rlFx "$composition" mkosi.profiles | sort) == $'mkosi.profiles/snow/mkosi.conf\nmkosi.profiles/snowfield/mkosi.conf' ]]
grep -Fxq 'ExtraTrees=%D/shared/snow/tree' shared/composition/snow/mkosi.conf
[[ ! -e $tree/etc/flatpak/installations.d/snow-gtk-themes.conf ]]
for theme in Snow Snow-light; do
    grep -Fxq "L $extpath/org.gtk.Gtk3theme.$theme/$arch - - - - $payload/$arch" "$rules"
    grep -Fxq "lib/flatpak/extension/org.gtk.Gtk3theme.$theme/$arch"$'\ttmpfiles' shared/composition/snow/var-outcomes.txt
done
[[ $(grep -cv '^#\|^$' "$rules") == 2 ]]
for variant in '' '-dark'; do
    expected="@import url(\"resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained$variant.css\");"
    [[ $(tail -n +2 "$tree$payload/$arch/3.22/gtk$variant.css") == "$expected" ]]
done

work=$(mktemp -d)
trap 'chmod -R u+w "$work"; rm -rf -- "$work"' EXIT
image="$work/image"
export HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_DATA_HOME="$work/data" XDG_CACHE_HOME="$work/cache"
export FLATPAK_USER_DIR="$work/user" FLATPAK_SYSTEM_DIR="$image/var/lib/flatpak"
export FLATPAK_CONFIG_DIR="$work/flatpak-config" FLATPAK_DATA_DIR="$work/flatpak-data"
mkdir -p "$HOME" "$image$extpath/org.gtk.Gtk3theme.Snow/$arch" "$image$payload"
cp -R "$tree$payload/." "$image$payload/"
printf 'existing\n' > "$image$extpath/org.gtk.Gtk3theme.Snow/$arch/sentinel"
systemd-tmpfiles --create --root="$image" "$rules"
[[ $(cat "$image$extpath/org.gtk.Gtk3theme.Snow/$arch/sentinel") == existing ]]
[[ ! -L $image$extpath/org.gtk.Gtk3theme.Snow/$arch ]]
rm -r "$image$extpath/org.gtk.Gtk3theme.Snow/$arch"
systemd-tmpfiles --create --root="$image" "$rules"
for theme in Snow Snow-light; do
    link="$image$extpath/org.gtk.Gtk3theme.$theme/$arch"
    [[ $(readlink "$link") == "$payload/$arch" ]]
    # Flatpak runs outside the fixture's --root, so relocate its link target.
    ln -sfn "$image$payload/$arch" "$link"
done
chmod -R a-w "$image$payload"
mv "$image$payload" "$work/aliases"
mv "$image$extpath" "$work/links"

# Build tiny local bundles so update, repair and uninstall have real refs to
# operate on; no installed runtime, remote or network is needed.
platform=org.example.SnowThemeTest.Platform
app=org.example.SnowThemeTest
runtime="runtime/$platform/$arch/test"
mkdir -p "$work/build-runtime/usr/share/runtime/share/themes" "$work/build-app/files/bin" "$work/build-theme/files"
mkdir -p "$work/build-runtime/files" "$work/build-app/export"
touch "$work/build-runtime/usr/share/runtime/share/themes/.keep"
cat > "$work/build-runtime/metadata" <<EOF_RUNTIME
[Runtime]
name=$platform

[Extension org.gtk.Gtk3theme]
directory=share/runtime/share/themes
subdirectories=true
subdirectory-suffix=gtk-3.0
no-autodownload=true
version=3.22
download-if=active-gtk-theme
EOF_RUNTIME
cat > "$work/build-app/metadata" <<EOF_APP
[Application]
name=$app
runtime=$platform/$arch/test
sdk=$platform/$arch/test
command=probe
EOF_APP
if [[ ${1:-} == --sandbox ]]; then
    cc -static -x c - -o "$work/build-app/files/bin/probe" <<'EOF_C'
#include <stdio.h>
int main(void) {
    const char *names[] = {"Snow", "Snow-light"};
    for (int i = 0; i < 2; i++) {
        char path[256], line[256];
        snprintf(path, sizeof(path), "/usr/share/runtime/share/themes/%s/gtk-3.0/gtk.css", names[i]);
        FILE *f = fopen(path, "r");
        printf("%s: ", names[i]);
        if (f && fgets(line, sizeof(line), f)) fputs(line, stdout);
        else puts("absent");
        if (f) fclose(f);
    }
}
EOF_C
fi
flatpak build-export --runtime "$work/repo" "$work/build-runtime" test
flatpak build-export "$work/repo" "$work/build-app" test
flatpak build-bundle --runtime "$work/repo" "$work/runtime.flatpak" "$platform" test
flatpak build-bundle "$work/repo" "$work/app.flatpak" "$app" test
printf '[Runtime]\nname=org.gtk.Gtk3theme.Snow\n\n[ExtensionOf]\nref=%s\n' "$runtime" > "$work/build-theme/metadata"
printf 'installed theme\n' > "$work/build-theme/files/gtk.css"
flatpak build-export --runtime "$work/repo" "$work/build-theme" 3.22
flatpak build-bundle --runtime "$work/repo" "$work/theme.flatpak" org.gtk.Gtk3theme.Snow 3.22
printf '[Runtime]\nname=org.gtk.Gtk3theme.Snow-light\n\n[ExtensionOf]\nref=%s\npriority=1001\n' "$runtime" > "$work/build-theme/metadata"
flatpak build-export --runtime "$work/repo" "$work/build-theme" 3.22
flatpak build-bundle --runtime "$work/repo" "$work/priority-theme.flatpak" org.gtk.Gtk3theme.Snow-light 3.22

refs() { flatpak list --columns=ref,installation | sort; }
# Compare the same transactions without links, with dangling links after
# rollback, and with active candidate links. --sandbox also tests what was
# actually mounted when the unmaintained and normal refs share a name.
maintain() {
    local scope
    for scope in --user --system; do
        flatpak repair "$scope" >&2
    done
    flatpak update --noninteractive >&2
    flatpak uninstall --unused --noninteractive >&2
    refs
}
probe() {
    local snow=$1 snow_light=$2 scope out
    for scope in --user --system; do
        out=$(flatpak run "$scope" "$app")
        [[ $out == "Snow: $snow"$'\n'"Snow-light: $snow_light" ]] || {
            printf 'unexpected %s %s output:\n%s\n' "$state" "$scope" "$out" >&2
            return 1
        }
    done
}
for state in baseline rollback candidate; do
    case $state in
        rollback) mv "$work/links" "$image$extpath" ;;
        candidate) mv "$work/aliases" "$image$payload" ;;
    esac
    for scope in --user --system; do
        flatpak install "$scope" --noninteractive --no-deps "$work/runtime.flatpak"
        flatpak install "$scope" --noninteractive --no-deps "$work/app.flatpak"
    done
    alias_css='/* SPDX-License-Identifier: LGPL-2.1-or-later */'
    expected=absent
    [[ $state != candidate ]] || expected=$alias_css
    if [[ ${1:-} == --sandbox ]]; then
        probe "$expected" "$expected"
    fi
    flatpak install --user --noninteractive --no-deps "$work/theme.flatpak"
    flatpak install --system --noninteractive --no-deps "$work/priority-theme.flatpak"
    if [[ ${1:-} == --sandbox ]]; then
        # Equal mount paths keep priority order: normal refs (priority 0)
        # bind after the local alias (1000), unlike the high-priority ref.
        expected='installed theme'
        [[ $state != candidate ]] || expected=$alias_css
        probe 'installed theme' "$expected"
    fi
    refs > "$work/$state-before"
    maintain > "$work/$state-after"
    flatpak uninstall --all --noninteractive
    [[ -z $(refs) ]]
    if [[ $state != baseline ]]; then
        for theme in Snow Snow-light; do
            [[ -L $image$extpath/org.gtk.Gtk3theme.$theme/$arch ]]
        done
        cmp "$work/baseline-before" "$work/$state-before"
        cmp "$work/baseline-after" "$work/$state-after"
    fi
done
echo "ok - managed Flatpak transactions are unchanged by the Snow theme links"
