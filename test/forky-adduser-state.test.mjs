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
// The paths must exist before starting accounts-daemon, but tmpfiles must
// never replace the in-use lock or seed, overwrite, or age account state.
test("Forky base prepares the transient lock and persistent state directory", () => {
  assert.deepEqual(directives(`${tree}tmpfiles.d/snosi-adduser.conf`).map((line) => line.split(/\s+/)), [
    ["f", "/run/adduser", "0644", "root", "root", "-", "-"],
    ["d", state, "0755", "root", "root", "-", "-"],
  ]);
});

test("Forky AccountsService can write the lock and the state directory, not their parents", () => {
  assert.deepEqual(directives(`${tree}systemd/system/accounts-daemon.service.d/50-snosi-adduser.conf`), [
    "[Service]",
    `ReadWritePaths=/run/adduser ${state}`,
  ]);
});
