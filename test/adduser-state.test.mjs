// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
const lock = "/run/adduser";
const state = "/var/lib/adduser";

function directives(path) {
  return readFileSync(new URL(path, root), "utf8")
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith("#"));
}

for (const suite of ["trixie", "forky"]) {
  const tree = `shared/suite/${suite}/base-tree`;
  const persistent = suite === "forky";

  test(`${suite} base includes its adduser configuration through its release-matched tree`, () => {
    const fragment = directives(`mkosi.images/base/mkosi.conf.d/${suite}.conf`);
    const content = fragment.indexOf("[Content]");
    assert.deepEqual(fragment.slice(0, content), ["[Match]", `Release=${suite}`]);
    assert.ok(fragment.slice(content + 1).includes(`ExtraTrees=%D/${tree}`));
  });

  // Neither rule may replace an active lock or seed, overwrite, or age
  // account history. Only Forky needs persistent adduser state.
  test(`${suite} tmpfiles prepares ${persistent ? "the lock and state directory" : "only the lock"}`, () => {
    const rules = [["f", lock, "0644", "root", "root", "-", "-"]];
    if (persistent) rules.push(["d", state, "0755", "root", "root", "-", "-"]);
    assert.deepEqual(directives(`${tree}/usr/lib/tmpfiles.d/snosi-adduser.conf`).map((line) => line.split(/\s+/)), rules);
  });

  test(`${suite} gives AccountsService write access only to its adduser paths`, () => {
    const writable = persistent ? `${lock} ${state}` : lock;
    assert.deepEqual(directives(`${tree}/usr/lib/systemd/system/accounts-daemon.service.d/50-snosi-adduser.conf`), [
      "[Service]",
      `ReadWritePaths=${writable}`,
    ]);
  });
}
