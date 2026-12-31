#!/bin/bash
# Shape test for the shipped installer catalog
# (shared/firn-installer/catalog.json, installed to /etc/firn/catalog.json,
# where it REPLACES firn's builtin catalog wholesale). firn tolerates
# unknown fields and missing optional ones, so a malformed entry here fails
# soft at the worst time -- on the installer ISO. Pin the contract:
#  - bare JSON array; every entry has family/name/description
#  - exactly four bootc entries carry ref (registry path) + cosign_pub_key;
#    no product
#  - every entry declares default_groups (frostyard/snosi#789), a nonempty
#    string array starting with sudo -- firn preselects these in the user
#    wizard (join-where-exists at install time)
#  - desktop entries carry the device/admin set, with kvm preselected
#    only on Snow and Snowfield; server entries get the minimal set
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
catalog="$root/shared/firn-installer/catalog.json"

test_number=0
failures=0
ok() { test_number=$((test_number + 1)); echo "ok $test_number - $1"; }
fail() { test_number=$((test_number + 1)); failures=$((failures + 1)); echo "not ok $test_number - $1"; }

jq -e 'type == "array" and length > 0' "$catalog" >/dev/null &&
    ok "catalog is a nonempty JSON array" || fail "catalog is a nonempty JSON array"

jq -e 'all(.[]; .family == "bootc")' "$catalog" >/dev/null &&
    ok "every entry is bootc" || fail "every entry is bootc"

jq -e 'length == 4 and ([.[].name] | sort == ["floe", "snow", "snowfield", "sundog"])' "$catalog" >/dev/null &&
    ok "catalog contains exactly the four bootc products" || fail "catalog contains exactly the four bootc products"

jq -e 'all(.[]; .name != "" and .description != "")' "$catalog" >/dev/null &&
    ok "every entry has family/name/description" || fail "every entry has family/name/description"

jq -e 'all(.[] | select(.family == "bootc");
        (.ref | test("^ghcr\\.io/frostyard/[a-z-]+:")) and .cosign_pub_key == "/usr/lib/snosi/cosign.pub" and (has("product") | not))' "$catalog" >/dev/null &&
    ok "bootc entries carry a frostyard ref + the shipped cosign key, no product" ||
    fail "bootc entries carry a frostyard ref + the shipped cosign key, no product"

jq -e 'all(.[]; (.default_groups | type == "array" and length > 0 and .[0] == "sudo" and all(.[]; type == "string" and . != "")))' "$catalog" >/dev/null &&
    ok "every entry declares default_groups, sudo first" ||
    fail "every entry declares default_groups, sudo first"

desktop='["sudo","adm","video","input","render","plugdev","netdev","lpadmin","scanner"]'
snow=$(jq -c '. + ["kvm"]' <<<"$desktop")
server='["sudo","adm","netdev"]'
jq -e --argjson desktop "$desktop" --argjson snow "$snow" --argjson server "$server" '
    all(.[]; .default_groups == (if .name == "floe" then $server
        elif .name == "snow" or .name == "snowfield" then $snow else $desktop end))' "$catalog" >/dev/null &&
    ok "group defaults include kvm on Snow and Snowfield only" ||
    fail "unexpected group defaults (kvm should be preselected on Snow and Snowfield only)"

# Every preselected group must exist in the images (join-where-exists would
# silently drop it): pinned against base's group sources plus the shared
# graphical set's packages. Static approximation: require each group to be a
# well-known Debian static group or one that base/greeter packages create.
# Debian udev declares kvm in /usr/lib/sysusers.d/debian-udev.conf and
# materializes it in the image's /etc/group at build time.
known="sudo adm video input render plugdev netdev lpadmin scanner kvm"
missing=$(jq -r '[.[].default_groups[]] | unique | .[]' "$catalog" | grep -vxF -f <(tr ' ' '\n' <<<"$known") || true)
if [[ -z "$missing" ]]; then
    ok "all preselected groups are in the vetted known-good set"
else
    fail "unvetted groups in default_groups: $missing (verify they exist in every image's /etc/group, then extend the known list)"
fi

echo
echo "# Results: $((test_number - failures)) passed, $failures failed, $test_number total"
((failures == 0))
