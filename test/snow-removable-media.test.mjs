// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");

test("Snow keeps the enabled /media mount but does not alias /run/media", () => {
  const vendorUnit = "usr/lib/systemd/system/media.mount";
  const snowUnit = new URL(`../shared/snow/tree/${vendorUnit}`, import.meta.url);
  const unit = existsSync(snowUnit)
    ? readFileSync(snowUnit, "utf8")
    : read(`mkosi.images/base/mkosi.extra/${vendorUnit}`);
  const mount = unit.split(/^\[Mount\]$/m)[1]?.split(/^\[/m)[0];
  assert.ok(mount, "missing [Mount] section");
  assert.match(mount, /^What=tmpfs$/m);
  assert.match(mount, /^Where=\/media$/m);
  assert.match(mount, /^Type=tmpfs$/m);
  const options = mount.match(/^Options=(.*)$/m)?.[1].split(",") ?? [];
  for (const option of ["mode=0755", "nosuid", "nodev"]) {
    assert.ok(options.includes(option), `missing mount option: ${option}`);
  }
  for (const option of ["bind", "rbind", "ro"]) {
    assert.ok(!options.includes(option), `unexpected mount option: ${option}`);
  }
  assert.match(unit, /^Before=local-fs\.target sysinit\.target$/m);
  assert.match(unit, /^WantedBy=local-fs\.target$/m);
  assert.match(read("mkosi.images/base/mkosi.postinst.chroot"), /^systemctl enable media\.mount$/m);
});

test("Snow and Snowfield include the tree that replaces media.mount", () => {
  for (const profile of ["snow", "snowfield"]) {
    assert.match(read(`mkosi.profiles/${profile}/mkosi.conf`),
      /^Include=%D\/shared\/composition\/snow\/mkosi\.conf$/m);
  }
  assert.match(read("shared/composition/snow/mkosi.conf"),
    /^ExtraTrees=%D\/shared\/snow\/tree$/m);
});
