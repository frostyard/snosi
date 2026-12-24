#!/bin/bash
# Exercise GIO in a fixture with the base MIME cache and merged sysext files.
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
config=$repo/mkosi.images/github-copilot/mkosi.conf
extension=$repo/mkosi.images/github-copilot/mkosi.extra
# The publisher skips the already-published +r1 on both suites.
grep -qx 'Environment=SYSEXT_REVISION=2' "$config" || {
    echo 'Expected SYSEXT_REVISION=2 to publish the association at the same package version.' >&2
    exit 1
}
command -v gio >/dev/null || { echo 'Install libglib2.0-bin to run this test.' >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
apps=$work/merged/usr/share/applications
bin=$work/merged/usr/bin
mkdir -p "$apps" "$bin" "$work/home" "$work/config" "$work/system-config" "$work/data"
mkdir -m 700 "$work/runtime"
gio() {
    env -i PATH="$bin:$PATH" HOME="$work/home" LC_ALL=C \
        XDG_CONFIG_HOME="$work/config" XDG_CONFIG_DIRS="$work/system-config" \
        XDG_DATA_HOME="$work/data" XDG_DATA_DIRS="$work/merged/usr/share" \
        XDG_RUNTIME_DIR="$work/runtime" XDG_CURRENT_DESKTOP=GNOME DL_RESULT="$work/result" \
        gio "$@"
}

cat > "$bin/github" <<'EOF'
#!/bin/bash
printf 'copilot: %s\n' "$@" > "$DL_RESULT.tmp"
mv "$DL_RESULT.tmp" "$DL_RESULT"
EOF
sed 's/copilot: /other: /' "$bin/github" > "$bin/other"
chmod +x "$bin/github" "$bin/other"

# Dispatch-relevant fields from the pinned .deb's desktop entry, including
# declarations not indexed by the base cache and not registered by the fix.
cat > "$apps/GitHub Copilot.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=GitHub Copilot
Exec=github %u
MimeType=x-scheme-handler/github-app;x-scheme-handler/ghapp;x-scheme-handler/gh
EOF
cat > "$apps/other.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Other handler
Exec=other %u
MimeType=x-scheme-handler/snosi-fixture;
EOF
cat > "$apps/mimeinfo.cache" <<'EOF'
[MIME Cache]
x-scheme-handler/snosi-fixture=other.desktop;
EOF

uri='github-app://localhost/snosi-fixture?one=1&two=2'
expect_open() {
    local url=$1 expected=$2 attempt
    rm -f "$work/result"
    gio open "$url"
    # gio returns after spawning, not after the launcher writes its result.
    for ((attempt=0; attempt<100; attempt++)); do
        [[ ! -f "$work/result" ]] || break
        sleep 0.05
    done
    if [[ ! -f "$work/result" || $(cat "$work/result") != "$expected: $url" ]]; then
        echo "Expected $expected to receive $url verbatim" >&2
        exit 1
    fi
}

expect_no_handler() {
    local url=$1 output
    output=$(gio mime "x-scheme-handler/${url%%:*}")
    if [[ $output != 'No default applications for '* ]] || gio open "$url" 2>/dev/null; then
        printf 'Expected no handler for %s; got: %s\n' "$url" "$output" >&2
        exit 1
    fi
}

cp -a "$extension/." "$work/merged/"
expect_open "$uri" copilot
expect_open 'snosi-fixture://localhost/base-cache' other
expect_no_handler 'ghapp://localhost/untouched'
expect_no_handler 'gh://localhost/untouched'

# An existing user choice is higher precedence than a system association.
cat > "$work/config/mimeapps.list" <<'EOF'
[Default Applications]
x-scheme-handler/github-app=other.desktop;
[Added Associations]
x-scheme-handler/github-app=other.desktop;
EOF
expect_open "$uri" other

# Disabling removes the association and launcher, not the user's choice.
rm -- "$apps/mimeapps.list" "$apps/GitHub Copilot.desktop" "$bin/github"
expect_open "$uri" other

# No preference, or a leftover preference for the now absent app, must fail.
rm -- "$work/config/mimeapps.list"
expect_no_handler "$uri"
cat > "$work/config/mimeapps.list" <<'EOF'
[Default Applications]
x-scheme-handler/github-app=GitHub Copilot.desktop;
EOF
expect_no_handler "$uri"
expect_open 'snosi-fixture://localhost/base-cache' other
printf '%s\n' 'GitHub Copilot URL association passed enabled, user override and disabled cases.'
