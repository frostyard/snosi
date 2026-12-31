#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Repository-wide structural contract for tracked mkosi sysext definitions.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

validation_failures=0
test_failures=0

validation_error() {
    echo "FAIL: $*" >&2
    validation_failures=$((validation_failures + 1))
}

# Which tree a sysext is built against: `base`, `gui-base`, or empty when the
# config names none (then no Mesa-strip rule applies). BaseTrees= may sit in an
# [Include]d fragment (edge, bitwarden, localsend, obsidian, paseo), so follow
# one level of Include= like the sysext tests do.
basetrees_kind() { # repository-root config-path (already rooted, as the caller built it)
    local root=$1 config=$2 file include
    local -a files=("$config")
    while IFS= read -r include; do
        include=${include#Include=}
        include=${include#%D/}
        files+=("$root/$include")
    done < <(grep -E '^[[:space:]]*Include[[:space:]]*=' "$config" || true)
    for file in "${files[@]}"; do
        [[ -f $file ]] || continue
        if grep -Eq '^[[:space:]]*BaseTrees[[:space:]]*=[[:space:]]*%O/gui-base[[:space:]]*$' "$file"; then
            echo gui-base
            return 0
        fi
        if grep -Eq '^[[:space:]]*BaseTrees[[:space:]]*=[[:space:]]*%O/base[[:space:]]*$' "$file"; then
            echo base
            return 0
        fi
    done
    return 0
}

validate_inventory() {
    local root=$1
    local config config_path name required_paths metadata_dir
    local expected_transfer expected_feature file remainder component base_config
    local -a configs key_packages transfers features metadata_files
    local -A components=() orphan_reported=()

    validation_failures=0
    mapfile -t configs < <(
        git -C "$root" ls-files -- 'mkosi.images/*/mkosi.conf' |
            while IFS= read -r config; do
                grep -Eq '^[[:space:]]*Overlay[[:space:]]*=[[:space:]]*yes[[:space:]]*$' \
                    "$root/$config" && printf '%s\n' "$config"
            done
    )

    if ((${#configs[@]} == 0)); then
        validation_error "no tracked Overlay=yes sysext configs found"
    fi

    for config in "${configs[@]}"; do
        name=${config#mkosi.images/}
        name=${name%/mkosi.conf}
        config_path="$root/$config"
        components["$name"]=1

        required_paths="mkosi.images/$name/required-paths.txt"
        if ! git -C "$root" ls-files --error-unmatch -- "$required_paths" >/dev/null 2>&1; then
            validation_error "$name: missing tracked required-paths.txt"
        elif ! awk '!/^[[:space:]]*(#|$)/ { found=1 } END { exit !found }' \
            "$root/$required_paths"; then
            validation_error "$name: required-paths.txt has no path entries"
        fi

        # mkosi Overlay=yes removes every sysext path that also exists in base,
        # so such a file never reaches the delta (snosi#1111).
        while IFS= read -r file; do
            remainder=${file#"mkosi.images/$name/mkosi.extra/"}
            if git -C "$root" ls-files --error-unmatch -- \
                "mkosi.images/base/mkosi.extra/$remainder" >/dev/null 2>&1; then
                validation_error "$name: $remainder also exists in base; mkosi drops the sysext copy (snosi#1111)"
            fi
        done < <(git -C "$root" ls-files -- "mkosi.images/$name/mkosi.extra/")

        mapfile -t key_packages < <(
            grep -E '^[[:space:]]*Environment=' "$config_path" |
                grep -Eo 'KEYPACKAGE=[^[:space:],]+' || true
        )
        if ((${#key_packages[@]} != 1)) || [[ ${key_packages[0]:-} == "KEYPACKAGE=" ]]; then
            validation_error "$name: mkosi.conf must define exactly one nonempty KEYPACKAGE"
        fi

        for file in \
            '%D/shared/sysext/finalize/sysext-usr-only.sh' \
            '%D/shared/sysext/finalize/sysext-required-paths.sh' \
            '%D/shared/sysext/finalize/sysext-strip-icon-cache.sh' \
            '%D/shared/sysext/finalize/sysext-no-base-owned.sh' \
            '%D/shared/sysext/finalize/sysext-upholds-guard.sh' \
            '%D/shared/sysext/finalize/sysext-reload-manager-guard.sh'; do
            grep -E '^[[:space:]]*FinalizeScripts=' "$config_path" |
                grep -F "$file" >/dev/null ||
                validation_error "$name: mkosi.conf is missing finalizer $file"
        done

        # Mesa strip wiring (#1318). A sysext built against `base` installs the
        # trixie Mesa runtime into its delta; merged, that copy shadow-downgrades
        # the Mesa every product pins from trixie-backports. So every base-built
        # sysext must strip it, and every gui-base-built one must NOT: the
        # gui-base tripwire (sysext-no-divergent-libs.sh) has to keep seeing
        # Mesa if gui-base loses the package.
        local basetrees has_strip=no
        basetrees=$(basetrees_kind "$root" "$config_path")
        grep -E '^[[:space:]]*FinalizeScripts=' "$config_path" |
            grep -F '%D/shared/sysext/finalize/sysext-strip-product-mesa.sh' >/dev/null &&
            has_strip=yes
        case "$basetrees" in            base)
                if [[ $has_strip == no ]]; then
                    validation_error "$name: mkosi.conf is missing finalizer %D/shared/sysext/finalize/sysext-strip-product-mesa.sh; a base-built sysext delta carries the trixie Mesa runtime, which shadow-downgrades every product's trixie-backports Mesa (#1318)"
                fi
                ;;
            gui-base)
                if [[ $has_strip == yes ]]; then
                    validation_error "$name: a gui-base-built sysext must not run %D/shared/sysext/finalize/sysext-strip-product-mesa.sh; its sysext-no-divergent-libs.sh tripwire must still see Mesa if gui-base loses it (#1318)"
                fi
                ;;
        esac

        # Published sysexts are .raw.zst. CompressOutput= is SettingScope.local
        # in mkosi (never inherited from the root config), so every sysext must
        # set it itself; a bare .raw would silently republish uncompressed.
        grep -Eq '^[[:space:]]*CompressOutput[[:space:]]*=[[:space:]]*zstd[[:space:]]*$' \
            "$config_path" ||
            validation_error "$name: mkosi.conf must set CompressOutput=zstd"
        # Level 3 for every build; scripts/recompress-new-sysexts.sh gives the
        # few files that are new to the repository level 19 (ADR-0066).
        [[ $(grep -E '^[[:space:]]*CompressLevel[[:space:]]*=' "$config_path") == CompressLevel=3 ]] ||
            validation_error "$name: mkosi.conf must set CompressLevel=3 (scripts/recompress-new-sysexts.sh sets the published level)"

        metadata_dir="mkosi.images/base/mkosi.extra/usr/lib/sysupdate.$name.d"
        expected_transfer="$metadata_dir/$name.transfer"
        expected_feature="$metadata_dir/$name.feature"
        mapfile -t transfers < <(git -C "$root" ls-files -- "$metadata_dir/*.transfer")
        mapfile -t features < <(git -C "$root" ls-files -- "$metadata_dir/*.feature")

        if ((${#transfers[@]} != 1)) || [[ ${transfers[0]:-} != "$expected_transfer" ]]; then
            validation_error "$name: expected exactly one matching $expected_transfer"
        else
            grep -qx "Features=$name" "$root/$expected_transfer" ||
                validation_error "$name: transfer must select Features=$name"
            grep -qx 'Verify=true' "$root/$expected_transfer" ||
                validation_error "$name: transfer must set Verify=true"
        fi

        if ((${#features[@]} != 1)) || [[ ${features[0]:-} != "$expected_feature" ]]; then
            validation_error "$name: expected exactly one matching $expected_feature"
        fi
    done

    # updex decompresses .raw.zst in-process (klauspost/compress), but the
    # image must still carry the zstd CLI so an operator can unpack a
    # published sysext by hand. Packages= lists are multi-line in mkosi.conf:
    # the first token follows "Packages=", continuation lines are indented.
    base_config="mkosi.images/base/mkosi.conf"
    if ! git -C "$root" ls-files --error-unmatch -- "$base_config" >/dev/null 2>&1; then
        validation_error "base: missing tracked $base_config"
    elif ! awk '
        { line = $0 }
        /^[[:space:]]*Packages[[:space:]]*=/ { sub(/^[[:space:]]*Packages[[:space:]]*=/, "", line); inpkg = 1 }
        !/^[[:space:]]*Packages[[:space:]]*=/ && !/^[[:space:]]+[^[:space:]]/ { inpkg = 0 }
        inpkg { n = split(line, t, /[[:space:]]+/); for (i = 1; i <= n; i++) if (t[i] == "zstd") found = 1 }
        END { exit !found }' "$root/$base_config"; then
        validation_error "base: mkosi.conf must list the zstd package (sysexts publish as .raw.zst)"
    fi

    mapfile -t metadata_files < <(
        git -C "$root" ls-files -- \
            'mkosi.images/base/mkosi.extra/usr/lib/sysupdate.*.d/*'
    )
    for file in "${metadata_files[@]}"; do
        remainder=${file#mkosi.images/base/mkosi.extra/usr/lib/sysupdate.}
        component=${remainder%%.d/*}
        if [[ -z ${components["$component"]+x} && -z ${orphan_reported["$component"]+x} ]]; then
            validation_error "$component: orphan component-scoped sysext metadata"
            orphan_reported["$component"]=1
        fi
    done

    if ((validation_failures > 0)); then
        return 1
    fi

    echo "ok - ${#configs[@]} tracked sysext authoring contracts"
}

write_valid_fixture() {
    local root=$1
    local metadata_dir="$root/mkosi.images/base/mkosi.extra/usr/lib/sysupdate.fixture.d"

    mkdir -p "$root/mkosi.images/fixture" "$metadata_dir"
    cat >"$root/mkosi.images/fixture/mkosi.conf" <<'EOF'
[Output]
Overlay=yes
CompressOutput=zstd
CompressLevel=3

[Content]
BaseTrees=%O/base
FinalizeScripts=%D/shared/sysext/finalize/sysext-usr-only.sh,%D/shared/sysext/finalize/sysext-strip-product-mesa.sh,%D/shared/sysext/finalize/sysext-required-paths.sh,%D/shared/sysext/finalize/sysext-strip-icon-cache.sh,%D/shared/sysext/finalize/sysext-no-base-owned.sh,%D/shared/sysext/finalize/sysext-upholds-guard.sh,%D/shared/sysext/finalize/sysext-reload-manager-guard.sh

[Build]
Environment=KEYPACKAGE=fixture-package
EOF
    mkdir -p "$root/mkosi.images/base"
    cat >"$root/mkosi.images/base/mkosi.conf" <<'EOF'
[Content]
Packages=erofs-utils
         zstd
         curl
EOF
    printf '/usr/bin/fixture\n' >"$root/mkosi.images/fixture/required-paths.txt"
    cat >"$metadata_dir/fixture.transfer" <<'EOF'
[Transfer]
Features=fixture
Verify=true
EOF
    cat >"$metadata_dir/fixture.feature" <<'EOF'
[Feature]
Description=Fixture sysext
Enabled=false
EOF

    git -C "$root" init -q
    git -C "$root" add .
}

fixture_pass() {
    echo "PASS: $*"
}

fixture_fail() {
    echo "FAIL: $*" >&2
    test_failures=$((test_failures + 1))
}

run_negative_fixture() {
    local case_name=$1
    local expected=$2
    local root="$work_dir/$case_name"
    local metadata_dir="$root/mkosi.images/base/mkosi.extra/usr/lib"
    local output

    write_valid_fixture "$root"
    case "$case_name" in
        missing-required-paths)
            rm "$root/mkosi.images/fixture/required-paths.txt"
            git -C "$root" add -A
            ;;
        empty-required-paths)
            : >"$root/mkosi.images/fixture/required-paths.txt"
            git -C "$root" add mkosi.images/fixture/required-paths.txt
            ;;
        missing-keypackage)
            sed -i '/KEYPACKAGE=/d' "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        missing-finalizer)
            sed -i 's#,%D/shared/sysext/finalize/sysext-strip-icon-cache.sh##' \
                "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        missing-usr-only-finalizer)
            sed -i 's#%D/shared/sysext/finalize/sysext-usr-only.sh,##' \
                "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        missing-base-owned-finalizer)
            sed -i 's#,%D/shared/sysext/finalize/sysext-no-base-owned.sh##' \
                "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        missing-upholds-finalizer)
            sed -i 's#,%D/shared/sysext/finalize/sysext-upholds-guard.sh##' \
                "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        missing-reload-manager-finalizer)
            sed -i 's#,%D/shared/sysext/finalize/sysext-reload-manager-guard.sh##' \
                "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        missing-mesa-strip-finalizer)
            sed -i 's#%D/shared/sysext/finalize/sysext-strip-product-mesa.sh,##' \
                "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        mesa-strip-in-gui-base-sysext)
            sed -i 's#^BaseTrees=%O/base$#BaseTrees=%O/gui-base#' \
                "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        mismatched-feature)
            sed -i 's/Features=fixture/Features=other/' \
                "$metadata_dir/sysupdate.fixture.d/fixture.transfer"
            git -C "$root" add "$metadata_dir/sysupdate.fixture.d/fixture.transfer"
            ;;
        unsigned-transfer)
            sed -i 's/Verify=true/Verify=false/' \
                "$metadata_dir/sysupdate.fixture.d/fixture.transfer"
            git -C "$root" add "$metadata_dir/sysupdate.fixture.d/fixture.transfer"
            ;;
        uncompressed-output)
            sed -i '/^CompressOutput=/d' "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        slow-compress-level)
            sed -i 's/^CompressLevel=3$/CompressLevel=19/' "$root/mkosi.images/fixture/mkosi.conf"
            git -C "$root" add mkosi.images/fixture/mkosi.conf
            ;;
        base-without-zstd)
            sed -i '/^[[:space:]]*zstd$/d' "$root/mkosi.images/base/mkosi.conf"
            git -C "$root" add mkosi.images/base/mkosi.conf
            ;;
        base-path-collision)
            mkdir -p "$root/mkosi.images/fixture/mkosi.extra/usr/lib/tmpfiles.d" \
                "$metadata_dir/tmpfiles.d"
            printf 'd /x\n' >"$root/mkosi.images/fixture/mkosi.extra/usr/lib/tmpfiles.d/x.conf"
            printf 'd /x\n' >"$metadata_dir/tmpfiles.d/x.conf"
            git -C "$root" add -A
            ;;
        orphan-metadata)
            mkdir -p "$metadata_dir/sysupdate.orphan.d"
            printf '[Feature]\nDescription=Orphan\n' \
                >"$metadata_dir/sysupdate.orphan.d/orphan.feature"
            git -C "$root" add "$metadata_dir/sysupdate.orphan.d/orphan.feature"
            ;;
        *)
            fixture_fail "unknown fixture case $case_name"
            return
            ;;
    esac

    if output=$(validate_inventory "$root" 2>&1); then
        fixture_fail "$case_name was accepted"
    elif [[ $output == *"$expected"* ]]; then
        fixture_pass "$case_name is rejected"
    else
        fixture_fail "$case_name produced the wrong diagnostic: $output"
    fi
}

if [[ ${1:-} == --validate ]]; then
    [[ $# -eq 2 ]] || {
        echo "Usage: $0 --validate <repository-root>" >&2
        exit 2
    }
    validate_inventory "$2"
    exit
elif (($# != 0)); then
    echo "Usage: $0 [--validate <repository-root>]" >&2
    exit 2
fi

valid_fixture="$work_dir/valid"
write_valid_fixture "$valid_fixture"
if output=$(validate_inventory "$valid_fixture" 2>&1); then
    fixture_pass "valid component is accepted"
else
    fixture_fail "valid component was rejected: $output"
fi

run_negative_fixture missing-required-paths "missing tracked required-paths.txt"
run_negative_fixture empty-required-paths "required-paths.txt has no path entries"
run_negative_fixture missing-keypackage "exactly one nonempty KEYPACKAGE"
run_negative_fixture missing-finalizer "sysext-strip-icon-cache.sh"
run_negative_fixture missing-usr-only-finalizer "sysext-usr-only.sh"
run_negative_fixture missing-base-owned-finalizer "sysext-no-base-owned.sh"
run_negative_fixture missing-upholds-finalizer "sysext-upholds-guard.sh"
run_negative_fixture missing-reload-manager-finalizer "sysext-reload-manager-guard.sh"
run_negative_fixture missing-mesa-strip-finalizer "a base-built sysext delta carries the trixie Mesa runtime"
run_negative_fixture mesa-strip-in-gui-base-sysext "a gui-base-built sysext must not run"
run_negative_fixture mismatched-feature "transfer must select Features=fixture"
run_negative_fixture unsigned-transfer "transfer must set Verify=true"
run_negative_fixture orphan-metadata "orphan component-scoped sysext metadata"
run_negative_fixture uncompressed-output "must set CompressOutput=zstd"
run_negative_fixture slow-compress-level "must set CompressLevel=3"
run_negative_fixture base-without-zstd "must list the zstd package"
run_negative_fixture base-path-collision "mkosi drops the sysext copy"

# A GdkPixbuf loaders.cache is authoritative for the whole merged /usr. Prove
# the shared finalizer accepts a cache that registers SVG and rejects both
# ways the live 2026-09-01 GNOME icon regression could recur.
cache_root="$work_dir/gdk-pixbuf-cache"
cache_dir="$cache_root/usr/lib/x86_64-linux-gnu/gdk-pixbuf-2.0/2.10.0"
loader_path=/usr/lib/x86_64-linux-gnu/gdk-pixbuf-2.0/2.10.0/loaders/libpixbufloader_svg.so
cache_finalizer="$repo_root/shared/sysext/finalize/sysext-strip-icon-cache.sh"
mkdir -p "$cache_dir/loaders" "$cache_root/usr/share/icons/hicolor" \
    "$cache_root/usr/share/glib-2.0/schemas"
touch "$cache_root$loader_path"
printf '"%s"\n' "$loader_path" >"$cache_dir/loaders.cache"
touch "$cache_root/usr/share/icons/hicolor/icon-theme.cache" \
    "$cache_root/usr/share/glib-2.0/schemas/gschemas.compiled"
if BUILDROOT="$cache_root" IMAGE_ID=fixture "$cache_finalizer" >/dev/null 2>&1 &&
    [[ -f "$cache_dir/loaders.cache" ]] &&
    [[ ! -e "$cache_root/usr/share/icons/hicolor/icon-theme.cache" ]] &&
    [[ ! -e "$cache_root/usr/share/glib-2.0/schemas/gschemas.compiled" ]]; then
    fixture_pass "complete GdkPixbuf SVG cache is accepted while disposable caches are stripped"
else
    fixture_fail "complete GdkPixbuf SVG cache was not handled correctly"
fi

rm -f "$cache_root$loader_path"
if output=$(BUILDROOT="$cache_root" IMAGE_ID=fixture "$cache_finalizer" 2>&1); then
    fixture_fail "GdkPixbuf cache without an SVG loader was accepted"
elif [[ $output == *"has no SVG loader"* ]]; then
    fixture_pass "GdkPixbuf cache without an SVG loader is rejected"
else
    fixture_fail "missing SVG loader produced the wrong diagnostic: $output"
fi

touch "$cache_root$loader_path"
printf '"/usr/lib/example/libpixbufloader-bmp.so"\n' >"$cache_dir/loaders.cache"
if output=$(BUILDROOT="$cache_root" IMAGE_ID=fixture "$cache_finalizer" 2>&1); then
    fixture_fail "GdkPixbuf cache with an unregistered SVG loader was accepted"
elif [[ $output == *"does not register $loader_path"* ]]; then
    fixture_pass "GdkPixbuf cache with an unregistered SVG loader is rejected"
else
    fixture_fail "unregistered SVG loader produced the wrong diagnostic: $output"
fi

if ! validate_inventory "$repo_root"; then
    test_failures=$((test_failures + 1))
fi

if ((test_failures > 0)); then
    exit 1
fi

echo "sysext-authoring-contract-test: PASSED"
