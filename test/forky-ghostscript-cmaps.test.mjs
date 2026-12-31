// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
const baseFile = "mkosi.images/base/mkosi.extra/usr/lib/tmpfiles.d/ghostscript.conf";
const forkyFile = "shared/suite/forky/base-tree/usr/lib/tmpfiles.d/ghostscript-forky.conf";
const cmap = "/var/lib/ghostscript/CMap";

const expectedAdditions = new Map([
  [`${cmap}/Adobe-CNS1-7`, "/usr/share/poppler/cMap/Adobe-CNS1/Adobe-CNS1-7"],
  [`${cmap}/Adobe-Japan1-7`, "/usr/share/poppler/cMap/Adobe-Japan1/Adobe-Japan1-7"],
  [`${cmap}/Adobe-KR-0`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-0"],
  [`${cmap}/Adobe-KR-1`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-1"],
  [`${cmap}/Adobe-KR-2`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-2"],
  [`${cmap}/Adobe-KR-3`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-3"],
  [`${cmap}/Adobe-KR-4`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-4"],
  [`${cmap}/Adobe-KR-5`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-5"],
  [`${cmap}/Adobe-KR-6`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-6"],
  [`${cmap}/Adobe-KR-7`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-7"],
  [`${cmap}/Adobe-KR-8`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-8"],
  [`${cmap}/Adobe-KR-9`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-9"],
  [`${cmap}/Adobe-KR-UCS2`, "/usr/share/poppler/cMap/Adobe-KR/Adobe-KR-UCS2"],
  [`${cmap}/UniAKR-UTF16-H`, "/usr/share/poppler/cMap/Adobe-KR/UniAKR-UTF16-H"],
  [`${cmap}/UniAKR-UTF32-H`, "/usr/share/poppler/cMap/Adobe-KR/UniAKR-UTF32-H"],
  [`${cmap}/UniAKR-UTF8-H`, "/usr/share/poppler/cMap/Adobe-KR/UniAKR-UTF8-H"],
]);

function directives(path) {
  return readFileSync(new URL(path, root), "utf8")
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith("#"));
}

function links(path, linksOnly = false) {
  const result = new Map();
  for (const line of directives(path)) {
    const fields = line.split(/\s+/);
    if (linksOnly) assert.equal(fields[0], "L", `${path}: ${line}`);
    if (fields[0] !== "L") continue;
    assert.equal(fields.length, 7, `${path}: ${line}`);
    assert.deepEqual(fields.slice(2, 6), ["-", "-", "-", "-"], `${path}: ${line}`);
    assert(!result.has(fields[1]), `${path}: duplicate ${fields[1]}`);
    result.set(fields[1], fields[6]);
  }
  return result;
}

test("Forky supplements the 226 existing links with exactly the 16 package additions", () => {
  const existing = links(baseFile);
  const additions = links(forkyFile, true);
  assert.equal(existing.size, 226);
  assert.deepEqual(additions, expectedAdditions);
  for (const link of additions.keys()) {
    assert(!existing.has(link), `Forky supplement replaces an existing rule: ${link}`);
  }
  assert.equal(existing.size + additions.size, 242);
  for (const [link, target] of [...existing, ...additions]) {
    assert.equal(link, `${cmap}/${target.split("/").pop()}`);
  }
});

test("the existing product copies remain byte-identical to the base file", () => {
  const base = readFileSync(new URL(baseFile, root), "utf8");
  for (const path of [
    "shared/floe/tree/usr/lib/tmpfiles.d/ghostscript.conf",
    "shared/snow/tree/usr/lib/tmpfiles.d/ghostscript.conf",
  ]) {
    assert.equal(readFileSync(new URL(path, root), "utf8"), base, path);
  }
});
