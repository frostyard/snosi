// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
const tree = "shared/suite/forky/base-tree/usr/lib/";
const state = "/var/lib/adduser";

function directives(path) {
  return readFileSync(new URL(path, root), "utf8")
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith("#"));
}

// suite-isolation-test.sh checks that the tree resolves only on Forky.
// The boot rule and the sandbox exception must land together: a directory
// on a read-only mount still cannot hold adduser's state.lock.
test("Forky base creates only the directory, without replacing account state", () => {
  assert.deepEqual(directives(`${tree}tmpfiles.d/snosi-adduser.conf`).map((line) => line.split(/\s+/)), [
    ["d", state, "0755", "root", "root", "-", "-"],
  ]);
});

test("Forky AccountsService keeps its sandbox with a write exception only for adduser state", () => {
  assert.deepEqual(directives(`${tree}systemd/system/accounts-daemon.service.d/50-snosi-adduser.conf`), [
    "[Service]",
    `ReadWritePaths=${state}`,
  ]);
});
