#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

snow=shared/snow/tree/usr/lib
unit="$snow/systemd/system/snosi-package-history.service"
[[ -x shared/snow/tree/usr/libexec/snosi-package-history ]]
[[ $(readlink "$snow/systemd/system/multi-user.target.wants/snosi-package-history.service") == ../snosi-package-history.service ]]
grep -Fxq 'ExecStart=/usr/libexec/snosi-package-history' "$unit"
grep -Fxq 'StateDirectory=snosi-package-history' "$unit"
grep -Fxq 'StateDirectoryMode=0755' "$unit"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export STATE_DIRECTORY="$work/history"
root="$work/root"
mkdir -p "$STATE_DIRECTORY" "$root/usr/lib" "$root/usr/share/frostyard" "$work/bin"
export PATH="$work/bin:$PATH" LC_ALL=C
cat >"$work/bin/date" <<'SCRIPT'
#!/bin/bash
printf '%s\n' "$CAPTURED_AT"
SCRIPT
chmod +x "$work/bin/date"
src="$root/usr/share/frostyard/snow.packages.txt"
shopt -s nullglob
umask 077

boot_image() { # suite version capture-time packages-fixture
    printf 'IMAGE_ID=snow\nVERSION_CODENAME=%s\nIMAGE_VERSION=%s\n' "$1" "$2" >"$root/usr/lib/os-release"
    cp "test/fixtures/pkg-diff/$4.packages.txt" "$src"
    CAPTURED_AT=$3 shared/snow/tree/usr/libexec/snosi-package-history "$root"
}
boot_image trixie 20261229150000 20261229T150100Z running
first="$STATE_DIRECTORY/0000000001.20261229T150100Z.snow.trixie.20261229150000.packages.txt"
cmp "$src" "$first"
[[ $(stat -c '%a' "$first") == 644 ]]
boot_image trixie 20261229150000 20261229T150200Z running
entries=("$STATE_DIRECTORY"/*.packages.txt)
[[ ${#entries[@]} == 1 ]]

after="$STATE_DIRECTORY/0000000002.20261229T145900Z.snow.forky.20261229150000.packages.txt"
# The two suites can have the same version, and local clocks can go back.
boot_image forky 20261229150000 20261229T145900Z staged
cmp "$src" "$after"
boot_image trixie 20261229150000 20261229T150300Z running
cmp "$first" "$STATE_DIRECTORY/0000000003.20261229T150300Z.snow.trixie.20261229150000.packages.txt"
echo 'ok - readable snapshots record updates and rollbacks, not unchanged reboots'

for i in {4..12}; do
    printf -v version '202612291500%02d' "$i"
    boot_image trixie "$version" 20261229T150400Z staged
done
entries=("$STATE_DIRECTORY"/*.packages.txt)
[[ ${#entries[@]} == 10 && ${entries[0]##*/} == 0000000003.* && ${entries[-1]##*/} == 0000000012.* ]]
[[ ! -e $first && ! -e $after ]]
# Failed or missing data must not evict the saved lists or expose a partial one.
cat >"$work/bin/install" <<'SCRIPT'
#!/bin/bash
printf 'partial' >"${*: -1}"
exit 1
SCRIPT
chmod +x "$work/bin/install"
if boot_image trixie 20261229150013 20261229T150500Z staged; then
    echo 'not ok - failed write returned success' >&2
    exit 1
fi
rm "$src"
CAPTURED_AT=20261229T150500Z shared/snow/tree/usr/libexec/snosi-package-history "$root"
remaining=("$STATE_DIRECTORY"/* "$STATE_DIRECTORY"/.capture.*)
[[ ${remaining[*]} == "${entries[*]}" ]]
echo 'ok - only the last ten complete package lists are kept'
