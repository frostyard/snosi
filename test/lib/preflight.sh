#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Fail-closed probes for privileged/VM test scripts. Each distinguishes "the
# thing is absent" from "the inspection failed", because only the first may
# let a test pass. Exercised offline by test/preflight-probes-test.sh.
# This file is sourced -- do not execute directly.

# loop_device_attached <device> - 0 attached, 1 proven absent, 2 listing failed.
# Needs a successful `losetup --list`; a failed listing proves nothing.
loop_device_attached() {
    local device=$1 listing rc=0
    listing=$(losetup --list --noheadings --output NAME 2>&1) || return 2
    grep -Fx -- "$device" <<<"$listing" >/dev/null || rc=$?
    case $rc in
        0) return 0 ;;
        1) return 1 ;;
        *) return 2 ;; # grep itself failed: not proof of absence
    esac
}

# log_lines_lack <file> <first> <last> <fixed-pattern>
# Succeeds only when lines first..last of file exist (the file is readable and
# has at least <last> lines) and none contains the fixed pattern.
# Returns 1 when a line matches, 2 when the inspection itself failed or the
# log is too short to prove anything.
log_lines_lack() {
    local file=$1 first=$2 last=$3 pattern=$4 slice count rc
    [[ -r $file ]] || return 2
    slice=$(sed -n "${first},${last}p" "$file") || return 2
    count=$(wc -l <"$file") || return 2
    ((count >= last)) || return 2
    rc=0
    grep -F -- "$pattern" <<<"$slice" >/dev/null || rc=$?
    case $rc in
        1) return 0 ;;
        0) return 1 ;;
        *) return 2 ;;
    esac
}
