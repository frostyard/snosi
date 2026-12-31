// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import {
  chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const notice = "Homebrew on this computer belongs to another account, so Bold Brew here can't show or change its programs properly.";
const appStore = "You can find apps for this account in the App Store (Bazaar) instead.";
const products = ["snow", "floe"];

function fixture(t, product, { writable = true, prefixExists = true } = {}) {
  const root = mkdtempSync(join(tmpdir(), `snosi-bbrew-${product}-`));
  const prefix = join(root, "prefix");
  const bin = join(prefix, "bin");
  const externalBin = join(root, "external-bin");
  const events = join(root, "events");
  const helper = join(root, "bbrew-helper");
  mkdirSync(bin, { recursive: true });
  mkdirSync(externalBin);
  writeFileSync(events, "");
  t.after(() => {
    if (existsSync(prefix)) chmodSync(prefix, 0o755);
    rmSync(root, { recursive: true, force: true });
  });

  // Relocate only the fixed installation prefix so the unprivileged fixture
  // can model both writable and unreadable-for-writing Homebrew trees.
  const sourcePath = fileURLToPath(new URL(
    `../shared/${product}/tree/usr/bin/bbrew-helper`, import.meta.url));
  const source = readFileSync(sourcePath, "utf8");
  const relocated = source.replaceAll("/home/linuxbrew/.linuxbrew", prefix);
  assert.notEqual(relocated, source, "fixture must relocate the Homebrew prefix");
  writeFileSync(helper, relocated, { mode: 0o755 });

  const brew = `#!/bin/bash
[[ "\${1:-}" == shellenv ]] || exit 97
printf 'export PATH="%s:$PATH"\\n' "$FIXTURE_BIN"
`;
  const bbrew = `#!/bin/bash
{
  printf 'opened'
  for arg in "$@"; do printf ' <%s>' "$arg"; done
  printf '\\n'
} >>"$FIXTURE_EVENTS"
printf 'BBREW_OPENED\\n'
exit "$FIXTURE_BBREW_STATUS"
`;
  writeFileSync(join(bin, "brew"), brew, { mode: 0o755 });
  writeFileSync(join(bin, "bbrew"), bbrew, { mode: 0o755 });
  writeFileSync(join(externalBin, "bbrew"), bbrew, { mode: 0o755 });
  if (!prefixExists) rmSync(prefix, { recursive: true });
  if (!writable) chmodSync(prefix, 0o555);

  return {
    root, prefix, bin, externalBin, events, helper,
    env: {
      ...process.env,
      PATH: `${externalBin}:${process.env.PATH}`,
      FIXTURE_BIN: bin,
      FIXTURE_EVENTS: events,
      FIXTURE_BBREW_STATUS: "0",
    },
  };
}

function run(f, args = [], status = 0) {
  const result = spawnSync("/bin/bash", [
    "-c", '"$1" "${@:2}" 2>&1', "bbrew-fixture", f.helper, ...args,
  ], {
    env: { ...f.env, FIXTURE_BBREW_STATUS: String(status) },
    encoding: "utf8",
    timeout: 5000,
  });
  assert.ifError(result.error);
  return {
    code: result.status,
    output: result.stdout,
    events: readFileSync(f.events, "utf8"),
  };
}

function runInTerminal(f) {
  return new Promise((resolve, reject) => {
    const child = spawn("script", [
      "-q", "-e", "-c", `"${f.helper}" 2>&1`, "/dev/null",
    ], { env: f.env, stdio: ["pipe", "pipe", "pipe"] });
    let output = "";
    let sentKey = false;
    let openedBeforeKey = false;
    const timer = setTimeout(() => {
      child.kill();
      reject(new Error(`terminal fixture timed out: ${output}`));
    }, 5000);
    child.stdout.on("data", chunk => {
      output += chunk;
      if (!sentKey && output.includes("Press any key to continue.")) {
        openedBeforeKey = output.includes("BBREW_OPENED") ||
          readFileSync(f.events, "utf8") !== "";
        child.stdin.write("x");
        sentKey = true;
      }
    });
    child.on("error", error => {
      clearTimeout(timer);
      reject(error);
    });
    child.on("close", code => {
      clearTimeout(timer);
      resolve({
        code, output, sentKey, openedBeforeKey,
        events: readFileSync(f.events, "utf8"),
      });
    });
  });
}

for (const product of products) {
  test(`${product}: the Homebrew owner opens Bold Brew without a new notice or pause`, async t => {
    const f = fixture(t, product);
    const plain = run(f, ["--example", "argument with spaces"]);
    assert.equal(plain.code, 0, plain.output);
    assert.equal(plain.output.includes(notice), false);
    assert.equal(plain.output.includes("Press any key"), false);
    assert.equal(plain.events, "opened <--example> <argument with spaces>\n");

    const terminal = await runInTerminal(f);
    assert.equal(terminal.code, 0, terminal.output);
    assert.equal(terminal.output.includes(notice), false);
    assert.equal(terminal.output.includes("Press any key"), false);
    assert.equal(terminal.sentKey, false);
  });

  test(`${product}: a read-only prefix explains the limit before Bold Brew opens`, t => {
    const f = fixture(t, product, { writable: false });
    const result = run(f);
    assert.equal(result.code, 0, result.output);
    assert.ok(result.output.includes(notice), result.output);
    assert.ok(result.output.indexOf(notice) < result.output.indexOf("BBREW_OPENED"));
    assert.equal(result.output.includes("Press any key"), false, "a pipe must not pause");
    assert.equal(result.output.includes("Only that account"), false);
    assert.equal(result.output.includes(appStore), product === "snow");
    if (product === "floe") assert.doesNotMatch(result.output, /App Store|Bazaar/);
    assert.equal(result.events, "opened\n");
  });

  test(`${product}: a terminal waits for a key after the notice and before opening`, async t => {
    const f = fixture(t, product, { writable: false });
    const result = await runInTerminal(f);
    assert.equal(result.code, 0, result.output);
    assert.equal(result.sentKey, true, result.output);
    assert.equal(result.openedBeforeKey, false, result.output);
    assert.ok(result.output.includes(notice), result.output);
    assert.ok(result.output.includes("BBREW_OPENED"), result.output);
    assert.equal(result.events, "opened\n");
  });

  test(`${product}: no prefix does not claim another account owns Homebrew`, t => {
    const f = fixture(t, product, { prefixExists: false });
    const result = run(f);
    assert.equal(result.code, 0, result.output);
    assert.equal(result.output.includes(notice), false);
    assert.equal(result.output.includes("BBREW_OPENED"), true);
  });

  test(`${product}: Bold Brew failures remain visible without a false ownership claim`, t => {
    const f = fixture(t, product);
    const result = run(f, [], 1);
    assert.equal(result.code, 1);
    assert.match(result.output, /Bold Brew did not run successfully/);
    assert.equal(result.output.includes(notice), false);
    assert.equal(result.output.includes("Only that account"), false);
  });
}
