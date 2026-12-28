// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { lstatSync, readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url);

for (const tree of [
  "mkosi.images/base/mkosi.extra",
  "shared/snow/tree",
  "shared/floe/tree",
]) {
  for (const path of [
    "usr/libexec/bls-gc",
    "usr/lib/systemd/system/bls-garbage-collect.service",
    "usr/lib/systemd/system-preset/02-bls-gc.preset",
  ]) {
    test(`${tree} does not ship ${path}`, () => {
      assert.ok(!lstatSync(new URL(`${tree}/${path}`, root), { throwIfNoEntry: false }), `${tree}/${path} must be absent`);
    });
  }
}

test("base postinstall no longer manages the retired BLS cleanup unit", () => {
  const script = readFileSync(new URL("mkosi.images/base/mkosi.postinst.chroot", root), "utf8");
  assert.doesNotMatch(script, /bls-garbage-collect\.service/);
});
