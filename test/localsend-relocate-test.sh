#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$ROOT_DIR/shared/packages/localsend/relocate.sh"
postinst="$ROOT_DIR/shared/packages/localsend/mkosi.postinst.d/localsend.chroot"
finalize="$ROOT_DIR/mkosi.images/localsend/mkosi.finalize"
required="$ROOT_DIR/mkosi.images/localsend/required-paths.txt"

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

# Check wiring first so a revert fails on an assertion, not a missing script.
if grep -Fq '/usr/share/applications/' "$postinst"; then
    fail 'localsend.chroot names a fixed desktop file path'
fi
# The matched text is literal shell source, not an expansion.
# shellcheck disable=SC2016
relocate_re='^[[:space:]]*"\$SRCDIR/shared/packages/localsend/relocate\.sh" relocate /$'
dpkg_line=$(grep -nEm1 '^[[:space:]]*dpkg -i[[:space:]]' "$postinst" || true)
relocate_line=$(grep -nEm1 "$relocate_re" "$postinst" || true)
if [[ -z "$dpkg_line" || -z "$relocate_line" ]] || (( ${relocate_line%%:*} <= ${dpkg_line%%:*} )); then
    fail 'localsend.chroot does not run relocate.sh relocate / after dpkg -i'
fi
# The matched text is literal shell source, not an expansion.
# shellcheck disable=SC2016
check_re='^[[:space:]]*"\$SRCDIR/shared/packages/localsend/relocate\.sh" check "\$BUILDROOT"$'
if [[ ! -f "$finalize" ]] || ! grep -Eq "$check_re" "$finalize"; then
    fail 'mkosi.finalize does not check the build root with relocate.sh'
fi
if grep -vE '^[[:space:]]*#' "$required" | grep -E '\.desktop([[:space:]]|$)' >/dev/null; then
    fail 'required-paths.txt lists a fixed desktop file path'
fi
executable=/usr/lib/localsend_app/localsend_app
for path in "$executable" /usr/bin/localsend /usr/bin/localsend_app; do
    grep -Fxq "$path" "$required" || fail "required-paths.txt does not list $path"
done

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cases=0
old_executable=/opt/localsend_app/localsend_app
apps=usr/share/applications
old_desktop="$apps/localsend_app.desktop"
new_desktop="$apps/org.localsend.localsend_app.desktop"

make_tree() {
    local dir=$1 list=$2 mode path file count=0
    while read -r mode path; do
        case "$mode" in
            \#*|'') continue ;;
        esac
        # A fixture path must stay inside the fixture directory.
        case "/$path/" in
            */../*) fail "fixture path has a parent component: $path" ;;
        esac
        case "$mode" in
            d*) mkdir -p -- "$dir/${path#./}" ;;
            -*) file="$dir/${path#./}"
                mkdir -p -- "${file%/*}"
                touch -- "$file"
                if [[ "$mode" == *x* ]]; then
                    chmod 755 -- "$file"
                else
                    chmod 644 -- "$file"
                fi
                ;;
            *) fail "unexpected mode $mode in $list" ;;
        esac
        ((++count))
    done < "$list"
    (( count > 0 )) || fail "empty fixture: $list"
    mkdir -p -- "$dir/usr/bin"
    ln -s -- "$old_executable" "$dir/usr/bin/localsend_app"
}

for version in 1.18.2 1.19.0; do
    root="$work/$version"
    make_tree "$root" "$ROOT_DIR/test/fixtures/localsend/LocalSend-$version-linux-x86-64.files.txt"
    desktop=$old_desktop
    if [[ "$version" == 1.19.0 ]]; then desktop=$new_desktop; fi
    [[ -f "$root/$desktop" ]] || fail "$version fixture does not list $desktop"
    {
        printf '[Desktop Entry]\nType=Application\nName=LocalSend\nGenericName=An open source cross-platform alternative to AirDrop\nIcon=localsend_app\nExec=localsend_app %%U\nCategories=GTK;FileTransfer;Utility;\nKeywords=Sharing;LAN;Files;\nStartupNotify=true'
        if [[ "$version" == 1.19.0 ]]; then
            printf '\nStartupWMClass=org.localsend.localsend_app'
        fi
    } > "$root/$desktop"
    if [[ "$version" == 1.19.0 ]]; then cp -a -- "$root" "$work/unrelocated"; fi
    cp -- "$root/$desktop" "$work/desktop.before"

    "$script" relocate "$root" > "$work/stdout" || fail "$version relocate failed"
    if ! printf 'localsend: OK: /%s, 1 Exec lines, 2 links\n' "$desktop" | cmp -s - "$work/stdout"; then
        fail "$version relocate printed unexpected stdout"
    fi
    cmp -s -- "$work/desktop.before" "$root/$desktop" || fail "$version desktop file changed"
    [[ ! -e "$root/opt/localsend_app" && ! -L "$root/opt/localsend_app" ]] || fail "$version payload remains in /opt"
    for name in localsend localsend_app; do
        if ! target=$(readlink -n -- "$root/usr/bin/$name" && printf '.') || [[ "$target" != "$executable." ]]; then
            fail "$version /usr/bin/$name does not link to $executable"
        fi
    done
    "$script" check "$root" > /dev/null || fail "$version check failed"
    ((++cases))
done

# Give every case its own tree. By default, copy the relocated 1.19.0 tree.
copy_tree() {
    root="$work/$1"
    desktop="$root/$new_desktop"
    cp -a -- "$work/${2:-1.19.0}" "$root"
}

expect_failure() {
    local expected=$1 mode=$2
    if "$script" "$mode" "$root" > "$work/stdout" 2> "$work/stderr"; then
        fail "${root##*/} accepted by $mode"
    fi
    if ! grep -F -- "$expected" "$work/stderr" > /dev/null; then
        printf 'FAIL: %s stderr must contain: %s\n' "${root##*/}" "$expected" >&2
        printf '%s\n' "$(< "$work/stderr")" >&2
        exit 1
    fi
    ((++cases))
}

copy_tree no-desktop
rm -- "$desktop"
expect_failure 'no *localsend*.desktop file' check

copy_tree two-desktops
cp -- "$desktop" "$root/$old_desktop"
expect_failure 'multiple *localsend*.desktop files' check

copy_tree rewrite unrelocated
sed -i "s|^Exec=localsend_app |Exec=$old_executable |" "$desktop"
"$script" relocate "$root" > /dev/null || fail 'relocate did not accept the original /opt launcher'
grep -Fxq 'Exec=/usr/bin/localsend_app %U' "$desktop" || fail 'relocate did not rewrite the /opt launcher'
((++cases))

copy_tree stale-opt
sed -i 's|^Exec=.*|Exec=/opt/other/app|' "$desktop"
expect_failure 'stale /opt/ path' check

# The guard covers every launcher metadata line, not only Exec=: a stale
# /opt/ path in Comment= inside [Desktop Entry] must fail the check too.
copy_tree stale-comment
sed -i '/^\[Desktop Entry\]/a Comment=Send files over the LAN with /opt/localsend_app' "$desktop"
expect_failure 'stale /opt/ path' check

copy_tree wrong-exec
sed -i 's|^Exec=.*|Exec=other_program %U|' "$desktop"
expect_failure 'invalid launcher' check

copy_tree wrong-tryexec
printf '\nTryExec=/usr/bin/other\n' >> "$desktop"
expect_failure 'invalid launcher' check

copy_tree wrong-action
printf '\n[Desktop Action new]\nExec=other_program\n' >> "$desktop"
expect_failure 'invalid launcher' check

copy_tree missing-exec
sed -i '/^Exec=/d' "$desktop"
expect_failure 'no Exec= line' check

copy_tree wrong-last-exec
printf '\nExec=other_program' >> "$desktop"
expect_failure 'invalid launcher' check

copy_tree wrong-link
ln -sfn -- "$old_executable" "$root/usr/bin/localsend"
expect_failure '/usr/bin/localsend must be a symlink to' check

copy_tree missing-relocated-executable
rm -- "$root$executable"
expect_failure 'is not a regular executable file' check

copy_tree missing-original-executable unrelocated
rm -- "$root$old_executable"
expect_failure 'is not a regular executable file' relocate

copy_tree existing-destination unrelocated
mkdir -p -- "$root${executable%/*}"
expect_failure 'already exists' relocate

copy_tree unknown-mode
expect_failure 'usage:' foo

# A failing find must fail the scan, not pass with its partial output.
# The shim fails only for this case's synthetic applications directory.
copy_tree find-fail
mkdir -p -- "$work/find-shim"
{
    printf '#!/bin/bash\n'
    printf 'if [[ ${2:-} == *find-fail* ]]; then\n'
    printf '    printf "%%s\\0" "$2/org.localsend.localsend_app.desktop"\n'
    printf '    exit 1\n'
    printf 'fi\n'
    printf 'exec /usr/bin/find "$@"\n'
} > "$work/find-shim/find"
chmod 755 -- "$work/find-shim/find"
if env PATH="$work/find-shim:$PATH" "$script" check "$root" > "$work/stdout" 2> "$work/stderr"; then
    fail 'find-fail accepted a partial scan from a failing find'
fi
grep -F 'cannot scan /usr/share/applications' "$work/stderr" > /dev/null || {
    printf 'FAIL: find-fail stderr must contain: cannot scan /usr/share/applications\n' >&2
    cat -- "$work/stderr" >&2
    exit 1
}
((++cases))

copy_tree symlink-desktop
rm -- "$desktop"
ln -s -- /nowhere/org.localsend.localsend_app.desktop "$desktop"
expect_failure 'symlinked *localsend*.desktop file' check

# A symlink next to the real file must fail with the symlink diagnostic,
# not fall through to the ambiguity check or select either file.
copy_tree symlink-plus-file
ln -s -- /nowhere/localsend_app.desktop "$root/$old_desktop"
expect_failure 'symlinked *localsend*.desktop file' check

# The postinst passes ROOT as a path with a trailing slash; the check must
# accept it and print the same exact line as without the slash.
copy_tree trailing-slash
"$script" check "$root/" > "$work/stdout" || fail 'trailing-slash ROOT rejected'
if ! printf 'localsend: OK: /%s, 1 Exec lines, 2 links\n' "$new_desktop" | cmp -s - "$work/stdout"; then
    fail 'trailing-slash ROOT printed unexpected stdout'
fi
((++cases))

# The fixture helper refuses a list path with a parent component before
# creating anything; the guard runs in a subshell so nothing is written.
printf 'd ../escape-from-fixture\n' > "$work/dotdot.list"
if ( make_tree "$work/dotdot" "$work/dotdot.list" ) > /dev/null 2> "$work/stderr"; then
    fail 'make_tree accepted a fixture path with a parent component'
fi
grep -F 'parent component' "$work/stderr" > /dev/null || fail 'make_tree guard does not name the parent component'
[[ ! -e "$work/escape-from-fixture" ]] || fail 'make_tree wrote outside the fixture directory'
((++cases))

echo "localsend-relocate-test: PASSED ($cases cases)"
