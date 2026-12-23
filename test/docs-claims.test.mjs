// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
const read = (path) => readFileSync(new URL(path, root), "utf8");
const firstWord = (text) => text.trim().split(/\s+/)[0]
  .replace(/[^\p{L}\p{N}]/gu, "").toLowerCase();

// docs/plans/TEMPLATE.md lists exactly these status words. A plan's status is
// the word alone, or the word followed by " — " and a short justification.
const PLAN_STATUS_WORDS = ["Proposed", "Planned", "In progress", "Shipped", "Superseded", "Abandoned"];
const STATUS_ALTERNATION = PLAN_STATUS_WORDS.map((word) => word.replace(/ /g, "\\s+")).join("|");
const PLAN_STATUS_PATTERN = new RegExp(`^(${STATUS_ALTERNATION})(?=$|[\\t ]+—[\\t ]+\\S)`);
const INDEX_STATUS_PATTERN = new RegExp(`^(${STATUS_ALTERNATION})(?=$|:)`);
// The status word a plan or index status starts with, or null when it does not
// start with one of the template's words. The index may add a colon before its
// justification.
const statusWord = (text, { allowColon = false } = {}) => {
  const match = (allowColon ? INDEX_STATUS_PATTERN : PLAN_STATUS_PATTERN)
    .exec(text.trim());
  return match ? match[1].replace(/\s+/g, " ") : null;
};
// Only the first H1 and its following **Status:** line are authoritative; a
// later marker cannot stand in for them.
const readPlanStatus = (text) => {
  const lines = text.split(/\r?\n/);
  let line = 0;
  while (line < lines.length && lines[line].trim() === "") line += 1;
  if (!/^#[ \t]+\S/.test(lines[line] ?? "")) return { problem: `must start with its H1 heading (line ${line + 1} is ${JSON.stringify((lines[line] ?? "").trim())})` };
  line += 1;
  while (line < lines.length && lines[line].trim() === "") line += 1;
  const status = /^\*\*Status:\*\*[\t ]*(.*)$/.exec(lines[line] ?? "");
  if (!status) return { problem: `must put its **Status:** line immediately after the H1 (line ${line + 1} is ${JSON.stringify((lines[line] ?? "").trim())})` };
  if (!PLAN_STATUS_PATTERN.test(status[1].trim())) return { problem: `has an invalid **Status:** value '${status[1]}' (use ${PLAN_STATUS_WORDS.join(", ")}, optionally followed by " — " and a justification)` };
  return { word: statusWord(status[1]) };
};
// A plan file's status problem, or null when the plan is well formed.
const planStatusProblem = (text) => readPlanStatus(text).problem ?? null;
test("AGENTS.md counts the Frostyard policy scopes", () => {
  const claim = read("AGENTS.md").match(/\b([a-z]+)\s+Frostyard\s+scopes\b/i);
  assert.ok(claim, "AGENTS.md must give a number word before 'Frostyard scopes'");
  const policy = JSON.parse(read("shared/bootc-secure/tree/etc/containers/policy.json"));
  const scopes = new Set(Object.keys(policy.transports.docker)
    .filter((key) => /^ghcr\.io\/frostyard\/[^/]+$/.test(key)));
  const words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];
  assert.ok(scopes.size >= 1 && scopes.size <= words.length,
    `Frostyard scope count ${scopes.size} must have a number word from 1 to 10`);
  assert.equal(claim[1].toLowerCase(), words[scopes.size - 1],
    `AGENTS.md says '${claim[1]} Frostyard scopes'; policy has ${scopes.size}`);
});

test("the Current Sysexts table lists every sysext image", () => {
  const formats = imageFormats(new URL("mkosi.images/", root));
  for (const [name, format] of formats) {
    assert.notEqual(format, null,
      `cannot classify mkosi.images/${name}: no Format= in mkosi.conf or mkosi.conf.d/*.conf`);
  }
  const images = [...formats].filter(([, format]) => format === "sysext")
    .map(([name]) => name);
  assert.ok(images.length > 0, "mkosi.images must contain sysext images");

  const doc = read("docs/design/sysexts.md");
  const heading = /^## Current Sysexts[ \t]*\r?\n/m.exec(doc);
  assert.ok(heading, "sysexts.md must have a ## Current Sysexts section");
  const section = doc.slice(heading.index + heading[0].length).split(/^#/m)[0];
  const rows = [...section.matchAll(/^\|\s*\*\*([^*]+)\*\*\s*\|/gm)]
    .map((match) => match[1]);
  assert.ok(rows.length > 0, "the Current Sysexts table must contain names");
  assert.equal(new Set(rows).size, rows.length, "the Current Sysexts table must not repeat names");

  const missing = images.filter((name) => !rows.includes(name)).sort();
  const extra = rows.filter((name) => !images.includes(name)).sort();
  assert.deepEqual(rows.sort(), images.sort(),
    `Sysexts with no row: ${missing.join(", ") || "none"}; rows with no sysext: ${extra.join(", ") || "none"}`);
});

test("the ADR index agrees with every ADR status", () => {
  const index = read("docs/README.md");
  const heading = /^### Decisions \(ADRs\)[ \t]*\r?\n/m.exec(index);
  assert.ok(heading, "docs/README.md must have a ### Decisions (ADRs) section");
  const section = index.slice(heading.index + heading[0].length).split(/^#/m)[0];
  const entries = [...section.matchAll(/^[-*][ \t]+.*(?:\r?\n[ \t]+.*)*/gm)]
    .map(([entry]) => entry);
  const files = readdirSync(new URL("docs/adr/", root))
    .filter((name) => /^\d{4}-.+\.md$/.test(name));
  for (const file of files) {
    const status = /^- \*\*Status:\*\*[ \t]*(.+)$/m.exec(read(`docs/adr/${file}`));
    assert.ok(status, `${file} must have a - **Status:** line`);
    const matches = entries.filter((entry) =>
      /^[-*][ \t]+\[[^\]]*\]\(([^)\s]+)\)/.exec(entry)?.[1] === `adr/${file}`);
    assert.equal(matches.length, 1, `${file} must have exactly 1 ADR index entry`);
    const marker = /\) — \*\*([^*]+?):?\*\*/.exec(matches[0]);
    const statusWord = firstWord(status[1]);
    if (statusWord === "proposed") {
      assert.ok(marker, `${file} is Proposed and must have an ADR index status marker`);
    }
    if (marker) {
      assert.equal(firstWord(marker[1]), statusWord,
        `${file}: ADR index status '${firstWord(marker[1])}' differs from ADR status '${statusWord}'`);
    }
  }
  assert.ok(files.length > 40, `expected more than 40 checked ADRs, got ${files.length}`);
});

test("the plan status guard rejects invalid words and misplaced lines", () => {
  for (const word of ["Done — shipped.", "Closed", "Superseded by ADR-0018"]) {
    assert.match(planStatusProblem(`# Plan\n\n**Status:** ${word}\n`),
      new RegExp(`invalid \\*\\*Status:\\*\\* value '${word.split(" ")[0]}`));
  }
  assert.match(planStatusProblem("# Plan\n\n**Date:** 2026-07-20\n**Status:** Abandoned — never scheduled.\n"),
    /immediately after the H1/);
  assert.equal(planStatusProblem("# Plan\n\n**Status:** Abandoned — never scheduled.\n"), null);
  assert.equal(planStatusProblem("# Plan\n\n**Status:** In progress\n"), null);
  assert.equal(planStatusProblem("# Plan\n\n**Status:** Shipped — `test/plan-test.sh` guards it.\n"), null);
  // A matching index entry does not make an invalid plan value valid.
  assert.equal(statusWord("Done: design only.", { allowColon: true }), null);
  assert.equal(statusWord("In progress: Phase 4 is open.", { allowColon: true }), "In progress");
});
test("the plan status guard reads only the document's own first heading", () => {
  const commented = "<!--\n# Example\n**Status:** Shipped — decoy\n-->\n# Real Plan\n\n**Date:** 2026-07-20\n**Status:** Abandoned — never scheduled.\n";
  const fenced = "```markdown\n# Example\n\n**Status:** Shipped — decoy\n```\n# Real Plan\n\n**Status:** Done — not the template's word.\n";
  for (const text of [commented, fenced]) {
    assert.match(planStatusProblem(text), /must start with its H1 heading/);
    assert.equal(readPlanStatus(text).word, undefined);
  }
  // A later H1 with a status cannot stand in for one missing after the real H1.
  assert.match(planStatusProblem("# Plan\n\n# Example\n\n**Status:** Shipped — decoy\n"),
    /must put its \*\*Status:\*\* line immediately after the H1/);
  // Initial blank lines are allowed, and a later marker is not authoritative.
  assert.equal(planStatusProblem("\n\n# Plan\n\n**Status:** In progress\n"), null);
  assert.equal(readPlanStatus("# Plan\n\n**Status:** In progress\n\n<!--\n**Status:** Shipped — decoy\n-->\n").word,
    "In progress");
});
test("every plan file puts a valid status word immediately after its H1", (t) => {
  const files = readdirSync(new URL("docs/plans/", root))
    .filter((name) => name.endsWith(".md") && name !== "TEMPLATE.md")
    .sort();
  assert.ok(files.length > 20,
    `expected more than 20 checked plan files, got ${files.length}`);
  const problems = [];
  for (const file of files) {
    const problem = planStatusProblem(read(`docs/plans/${file}`));
    if (problem) problems.push(`${file} ${problem}`);
  }
  assert.deepEqual(problems, [],
    `plan status problems (\n${problems.join("\n")}\n)`);
  t.diagnostic(`checked ${files.length} plan files`);
});
test("the Plans index agrees with every linked plan status", (t) => {
  const index = read("docs/README.md");
  const heading = /^### Plans[ \t]*\r?\n/m.exec(index);
  assert.ok(heading, "docs/README.md must have a ### Plans section");
  const section = index.slice(heading.index + heading[0].length)
    .split(/^#{1,6}[ \t]/m)[0];
  const entries = [...section.matchAll(/^[-*][ \t]+.*(?:\r?\n[ \t]+.*)*/gm)];
  assert.ok(entries.length > 0, "the Plans section must contain list entries");
  const linked = new Set();
  for (const [entry] of entries) {
    const links = [...entry.matchAll(/\[[^\]]*\]\((plans\/[^)\s]+\.md)\)/g)];
    assert.ok(links.length > 0, `Plans entry must link a plan: ${entry}`);
    const lastLink = links.at(-1);
    const status = entry.slice(lastLink.index + lastLink[0].length)
      .match(/\*\*([^*]+)\*\*/);
    assert.ok(status, `Plans entry must have a bold status after its links: ${entry}`);
    const indexedWord = statusWord(status[1], { allowColon: true });
    assert.ok(indexedWord,
      `Plans entry status '${status[1].trim()}' must start with one of ${PLAN_STATUS_WORDS.join(", ")}: ${entry}`);
    for (const [, path] of links) {
      linked.add(path);
      let plan;
      try {
        plan = read(`docs/${path}`);
      } catch (error) {
        assert.fail(`Plans entry links an unreadable file ${path}: ${entry}\n${error.message}`);
      }
      const parsed = readPlanStatus(plan);
      assert.ok(!parsed.problem, `${path} ${parsed.problem}: ${entry}`);
      assert.ok(parsed.word, `${path} must have a valid **Status:** value: ${entry}`);
      assert.equal(indexedWord, parsed.word,
        `Plans entry ${entry}\nIndex word '${indexedWord}' differs from ${path} word '${parsed.word}'`);
    }
  }
  const files = readdirSync(new URL("docs/plans/", root))
    .filter((name) => name.endsWith(".md") && name !== "TEMPLATE.md")
    .map((name) => `plans/${name}`)
    .sort();
  const unindexed = files.filter((file) => !linked.has(file));
  assert.deepEqual(unindexed, [],
    `plan files missing from the Plans index: ${unindexed.join(", ")}`);
  t.diagnostic(`checked ${entries.length} index entries and ${files.length} plan files`);
});

export function imageFormats(imagesDir) {
  const dir = imagesDir instanceof URL ? fileURLToPath(imagesDir) : imagesDir;
  const formats = new Map();
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (!entry.isDirectory()) continue;
    const config = join(dir, entry.name, "mkosi.conf");
    const fragments = join(dir, entry.name, "mkosi.conf.d");
    const files = [config];
    if (existsSync(fragments)) {
      files.push(...readdirSync(fragments).filter((name) => name.endsWith(".conf"))
        .sort().map((name) => join(fragments, name)));
    }
    let format = null;
    for (const file of files) {
      if (!existsSync(file)) continue;
      for (const match of readFileSync(file, "utf8").matchAll(/^Format=(\S+)\s*$/gm)) {
        format = match[1];
      }
    }
    formats.set(entry.name, format);
  }
  return formats;
}

test("imageFormats reads ordered fragments and retains unclassified images", () => {
  const dir = mkdtempSync(join(tmpdir(), "snosi-image-formats-"));
  try {
    const configs = {
      "a/mkosi.conf": "Format=sysext\n",
      "b/mkosi.conf": "[Output]\n",
      "b/mkosi.conf.d/10-format.conf": "Format=sysext\n",
      "c/mkosi.conf": "Format=directory\n",
      "d/mkosi.conf": "[Output]\n",
      "e/mkosi.conf": "Format=directory\n",
      "e/mkosi.conf.d/20.conf": "Format=sysext\n",
    };
    for (const [name, text] of Object.entries(configs)) {
      const file = join(dir, name);
      mkdirSync(join(file, ".."), { recursive: true });
      writeFileSync(file, text);
    }
    assert.deepEqual(imageFormats(dir), new Map([
      ["a", "sysext"], ["b", "sysext"], ["c", "directory"],
      ["d", null], ["e", "sysext"],
    ]));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

// The make verify recipe's executable command lines: comment lines (including
// `@#` and `-#` prefixed ones) are dropped, so a mention cannot satisfy the gate.
// Backslash-newline continuations are joined first, as GNU Make does, so a
// comment line ending in a backslash swallows the line after it.
const verifyRecipeCommands = (rawMakefile) => {
  const makefile = rawMakefile.replace(/\\\r?\n/g, " ");
  const recipe = /^verify:[^\n]*\r?\n((?:(?:\t[^\n]*|[ \t]*#[^\n]*|[ \t]*)\r?\n)+)/m.exec(makefile);
  if (!recipe) return null;
  return recipe[1].split(/\r?\n/)
    .filter((line) => line.startsWith("\t"))
    .map((line) => line.slice(1).replace(/^[@+\-\s]+/, "").trim())
    .filter((line) => line !== "" && !line.startsWith("#"));
};
const RETIREMENT_COMMAND = "python3 ./test/retirement-plan-test.py";
const runsRetirementGuard = (makefile) =>
  (verifyRecipeCommands(makefile) ?? []).includes(RETIREMENT_COMMAND);

test("make verify executes the retirement plan guard", () => {
  const makefile = read("Makefile");
  assert.ok(runsRetirementGuard(makefile),
    `the verify recipe must run ${RETIREMENT_COMMAND}`);
  const lines = makefile.split("\n");
  const dropped = (transform) => lines.map(transform).join("\n");
  const isGuard = (line) => line.trim() === RETIREMENT_COMMAND;
  assert.ok(!runsRetirementGuard(dropped((l) => isGuard(l) ? "" : l)),
    "a missing invocation must fail");
  assert.ok(!runsRetirementGuard(dropped((l) => isGuard(l) ? `\t# ${RETIREMENT_COMMAND}` : l)),
    "a commented-out invocation must fail");
  assert.ok(!runsRetirementGuard(dropped((l) => isGuard(l) ? `\t@# ${RETIREMENT_COMMAND}` : l)),
    "an @-prefixed comment must fail");
  // A backslash-continued comment swallows the invocation on the next line.
  assert.ok(!runsRetirementGuard(dropped((l) => isGuard(l)
      ? `# Temporarily disable retirement check \\\n\t${RETIREMENT_COMMAND}` : l)),
    "an invocation continued from a comment must fail");
  // The name in another recipe does not count as verify running it.
  assert.ok(!runsRetirementGuard(
    makefile.replace(/^\tpython3 \.\/test\/retirement-plan-test\.py\n/m, "")
      + `\nother:\n\t${RETIREMENT_COMMAND}\n`),
    "an invocation in another recipe must fail");
});
