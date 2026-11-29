// SPDX-License-Identifier: LGPL-2.1-or-later
// Guard core ADR-0089, ADR-0075 and repository baseline row B13.
// The guard needs `package-ecosystem` as the first key of each entry.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const root = new URL("../", import.meta.url);

function scalar(value) {
  const text = value.trim();
  return /^(["'])(.*)\1$/.exec(text)?.[2] ?? text;
}

// Read only the block form used by this file, not general YAML.
function dependabotGaps(text) {
  const gaps = [];
  const entries = [];
  let items = 0;
  let entry;
  for (const raw of text.split(/\r?\n/)) {
    if (/^\s*(?:#|$)/.test(raw)) continue;
    if (/^  - /.test(raw)) items++;
    const line = raw.replace(/\s+#.*$/, "").trimEnd();
    const start = /^  - package-ecosystem:(.*)$/.exec(line);
    if (start) {
      entry = { ecosystem: scalar(start[1]), lines: [] };
      entries.push(entry);
    } else if (/^ {4}/.test(line)) {
      entry?.lines.push(line);
    } else {
      entry = undefined;
    }

    const forbidden = /^\s*(?:-\s+)?(["']?)(group-by|applies-to)\1\s*:/.exec(line);
    if (forbidden) gaps.push(`${entry?.ecosystem || "Dependabot"}: ${forbidden[2]} is not allowed`);
  }
  if (entries.length === 0) gaps.push("Dependabot: no package-ecosystem entries");
  if (items !== entries.length) {
    gaps.push(`Dependabot: every updates entry must start with package-ecosystem (found ${items} items, ${entries.length} entries)`);
  }

  const counts = new Map();
  for (const { ecosystem, lines } of entries) {
    counts.set(ecosystem, (counts.get(ecosystem) ?? 0) + 1);
    if (!ecosystem) gaps.push("Dependabot: missing package-ecosystem value");
    const name = ecosystem || "Dependabot";

    function block(key) {
      const headers = lines.filter((line) => line.startsWith(`    ${key}:`));
      if (headers.length !== 1 || headers[0] !== `    ${key}:`) {
        gaps.push(`${name}: expected exactly one ${key}: block`);
        return;
      }
      const body = [];
      for (let i = lines.indexOf(headers[0]) + 1; /^ {6}/.test(lines[i] ?? ""); i++) {
        body.push(lines[i]);
      }
      return body;
    }

    const schedule = block("schedule");
    if (schedule) {
      const interval = /^      interval:(.*)$/.exec(schedule[0] ?? "");
      if (schedule.length !== 1 || !interval || scalar(interval[1]) !== "monthly") {
        const found = schedule.map((line) => line.trim()).join(", ") || "empty schedule";
        gaps.push(`${name}: schedule must contain only interval: monthly (found ${found})`);
      }
    }

    const groups = block("groups");
    if (groups && (groups.length !== 2 || !/^ {6}(?!-\s)\S[^:]*:$/.test(groups[0]) ||
      !/^ {7,}patterns:\s*\[\s*(["'])\*\1\s*\]$/.test(groups[1]))) {
      gaps.push(`${name}: groups must contain one group with only patterns: ["*"]`);
    }
  }
  for (const [ecosystem, count] of counts) {
    if (count > 1) gaps.push(`${ecosystem || "Dependabot"}: expected one entry, found ${count}`);
  }
  return gaps;
}

test(".github/dependabot.yml follows the Dependabot policy", () => {
  const text = readFileSync(new URL(".github/dependabot.yml", root), "utf8");
  assert.deepStrictEqual(dependabotGaps(text), []);
});

const valid = `version: 2
updates:
  - package-ecosystem: github-actions
    directory: /
    schedule:
      interval: monthly
    groups:
      actions:
        patterns: ["*"]
  - package-ecosystem: npm
    directory: /x
    schedule:
      interval: monthly
    groups:
      npm:
        patterns: ["*"]
`;

test("accepts one monthly, catch-all entry for each ecosystem", () => {
  assert.deepStrictEqual(dependabotGaps(valid), []);
  assert.deepStrictEqual(dependabotGaps(valid
    .replace("package-ecosystem: npm", 'package-ecosystem: "npm" # ecosystem')
    .replace("interval: monthly", "interval: 'monthly' # cadence")
    .replace('patterns: ["*"]', "# group-by: dependency-name\n\n        patterns: ['*'] # catch-all")), []);
});

for (const [name, fixture, expected] of [
  ["weekly interval", valid.replace("interval: monthly", "interval: weekly"), /github-actions:.*weekly/],
  ["quoted weekly interval", valid.replace("interval: monthly", 'interval: "weekly"'), /github-actions:.*weekly/],
  ["extra schedule key", valid.replace("interval: monthly", 'interval: monthly\n      day: "monday"'), /github-actions:.*day/],
  ["duplicate npm ecosystem", valid + valid.slice(valid.indexOf("  - package-ecosystem: npm")).replace("/x", "/y"), /npm:.*found 2/],
  ["no entries", valid.replace(/updates:[\s\S]*/, "updates: []\n"), /no package-ecosystem entries/],
  ["entry with directory first", valid + `  - directory: "/y"
    package-ecosystem: npm
    schedule:
      interval: monthly
    groups:
      npm:
        patterns: ["*"]
`, /must start with package-ecosystem/],
  ["group-by", valid.replace('patterns: ["*"]', 'patterns: ["*"]\n        group-by: dependency-name'), /github-actions: group-by/],
  ["applies-to", valid.replace('patterns: ["*"]', 'patterns: ["*"]\n        applies-to: security-updates'), /github-actions: applies-to/],
  ["two groups", valid.replace('patterns: ["*"]', 'patterns: ["*"]\n      other:\n        patterns: ["*"]'), /github-actions: groups/],
  ["no schedule", valid.replace("    schedule:\n      interval: monthly\n", ""), /github-actions:.*schedule/],
  ["no groups", valid.replace('    groups:\n      actions:\n        patterns: ["*"]\n', ""), /github-actions:.*groups/],
  ["non-catch-all pattern", valid.replace('patterns: ["*"]', 'patterns: ["actions/*"]'), /github-actions: groups/],
]) {
  test(`rejects ${name}`, () => {
    assert.match(dependabotGaps(fixture).join("\n"), expected);
  });
}
