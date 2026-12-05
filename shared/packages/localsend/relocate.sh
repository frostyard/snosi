#!/bin/bash
# Relocate the LocalSend deb payload from /opt to /usr/lib (a sysext ships only
# /usr; /opt is /var-backed at runtime) and check its launcher. The desktop file
# name depends on the version (1.18.2 localsend_app.desktop, 1.19.0
# org.localsend.localsend_app.desktop), so find it instead of naming it.
#   relocate.sh relocate ROOT   move, link, rewrite, then check (postinst)
#   relocate.sh check ROOT      check only (mkosi.finalize)
set -euo pipefail

fail() {
    printf 'localsend: %s\n' "$@" >&2
    exit 1
}

if [[ $# != 2 || -z "$2" || ( "$1" != relocate && "$1" != check ) ]]; then
    fail 'usage: relocate.sh relocate ROOT or relocate.sh check ROOT'
fi

mode=$1
root=${2%/}
apps="$root/usr/share/applications"
lib="$root/usr/lib/localsend_app"
bin="$root/usr/bin"
executable=/usr/lib/localsend_app/localsend_app

find_desktop() {
    local scan file
    local -a entries=() links=()
    if [[ -d "$apps" ]]; then
        # Read NUL-delimited names and check that find completed successfully.
        # Symlinks are collected separately: a symlinked desktop file is a
        # layout the package must not ship, and counting it as a plain match
        # would let it bypass the ambiguity check or be read and rewritten.
        exec {scan}< <(find -- "$apps" -maxdepth 1 \( -type f -o -type l \) -iname '*localsend*.desktop' -print0 2>/dev/null)
        local pid=$!
        while IFS= read -r -d '' -u "$scan" file; do
            if [[ -L "$file" ]]; then
                links+=("${file#"$root"}")
            else
                entries+=("${file#"$root"}")
            fi
        done
        exec {scan}<&-
        wait "$pid" || fail 'cannot scan /usr/share/applications'
        if (( ${#links[@]} > 0 )); then
            fail 'symlinked *localsend*.desktop file in /usr/share/applications:' "${links[@]}"
        fi
    fi
    case ${#entries[@]} in
        0) fail 'no *localsend*.desktop file in /usr/share/applications: the package layout changed' ;;
        1) desktop=${entries[0]} ;;
        *) fail 'multiple *localsend*.desktop files in /usr/share/applications:' "${entries[@]}" ;;
    esac
}

require_executable() {
    [[ -f "$root$1" && -x "$root$1" && ! -L "$root$1" ]] || fail "$1 is not a regular executable file"
}

if [[ "$mode" == relocate ]]; then
    require_executable /opt/localsend_app/localsend_app
    [[ ! -e "$lib" && ! -L "$lib" ]] || fail '/usr/lib/localsend_app already exists'
    mkdir -p -- "$root/usr/lib" "$bin" || fail 'cannot create /usr/lib or /usr/bin'
    mv -- "$root/opt/localsend_app" "$lib" || fail 'cannot move /opt/localsend_app to /usr/lib/localsend_app'
    for name in localsend localsend_app; do
        ln -sfnT -- "$executable" "$bin/$name" || fail "cannot link /usr/bin/$name"
    done
    find_desktop
    sed -i 's|/opt/localsend_app/localsend_app|/usr/bin/localsend_app|g' "$root$desktop" || fail "cannot rewrite $desktop"
fi

find_desktop
exec_count=0
{ exec {entry}< "$root$desktop"; } 2>/dev/null || fail "cannot read $desktop"
while IFS= read -r -u "$entry" line || [[ -n "$line" ]]; do
    # Strict on purpose: no line of the launcher metadata (Exec=, Comment=,
    # Keywords= or anything else) may keep an /opt/ path, because this is a
    # /usr-only extension and /opt is /var-backed at runtime.
    [[ "$line" != *'/opt/'* ]] || fail "stale /opt/ path in $desktop: $line"
    case "$line" in
        Exec=*|TryExec=*)
            IFS=' ' read -r word _ <<< "${line#*=}"
            [[ "$word" == localsend_app || "$word" == /usr/bin/localsend_app ]] || fail "invalid launcher in $desktop: $line"
            if [[ "$line" == Exec=* ]]; then
                ((++exec_count))
            fi
            ;;
    esac
done
exec {entry}<&-
(( exec_count > 0 )) || fail "no Exec= line in $desktop"

require_executable "$executable"
for name in localsend localsend_app; do
    # Keep trailing newlines in the target so the comparison is exact.
    if ! target=$(readlink -n -- "$bin/$name" 2>/dev/null && printf '.') || [[ "$target" != "$executable." ]]; then
        fail "/usr/bin/$name must be a symlink to $executable"
    fi
done
printf 'localsend: OK: %s, %d Exec lines, 2 links\n' "$desktop" "$exec_count"
