// SPDX-License-Identifier: LGPL-2.1-or-later
// Contract tests for shared/packages/chrome/stage.py using synthetic trees.
import { test, after } from "node:test";
import assert from "node:assert/strict";
import {
  chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readdirSync,
  readFileSync, readlinkSync, realpathSync, rmSync, symlinkSync, writeFileSync,
} from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const stage = fileURLToPath(new URL("../shared/packages/chrome/stage.py", import.meta.url));
const work = mkdtempSync(join(tmpdir(), "chrome-stage-"));
after(() => rmSync(work, { recursive: true, force: true }));

const SIZES = [16, 24, 32, 48, 64, 128, 256];
const DESKTOP_A = "[Desktop Entry]\nName=Google Chrome\nExec=/usr/bin/google-chrome-stable %U\n" +
  "Actions=new-window;new-private-window;\n\n" +
  "[Desktop Action new-window]\nName=New Window\nExec=/usr/bin/google-chrome-stable\n\n" +
  "[Desktop Action new-private-window]\nName=New Incognito Window\nExec=/usr/bin/google-chrome-stable --incognito\n";
const DESKTOP_B = "[Desktop Entry]\nName=Google Chrome\nNoDisplay=true\nExec=/usr/bin/google-chrome-stable %U\n" +
  "Actions=new-window;\n\n[Desktop Action new-window]\nName=New Window\nExec=/usr/bin/google-chrome-stable\n";
let n = 0;

function put(root, rel, data, mode = 0o644) {
  const p = join(root, rel);
  mkdirSync(dirname(p), { recursive: true });
  writeFileSync(p, data);
  chmodSync(p, mode);
}

function makeSource() {
  const src = join(work, `src${n++}`, "pkg");
  const c = "opt/google/chrome";
  put(src, `${c}/chrome`, Buffer.from([0x7f, 0x45, 0x4c, 0x46, 0, 1, 2]), 0o755);
  put(src, `${c}/google-chrome`, "#!/bin/sh\nexec /opt/google/chrome/chrome \"$@\"\n", 0o755);
  put(src, `${c}/chrome-sandbox`, "sandbox", 0o4755);
  chmodSync(join(src, c, "chrome-sandbox"), 0o4755);
  put(src, `${c}/chrome_100_percent.pak`, "pak", 0o644);
  put(src, `${c}/locales/en-US.pak`, "en", 0o644);
  put(src, `${c}/WidevineCdm/_platform_specific/linux_x64/libwidevinecdm.so`, "w", 0o755);
  for (const s of SIZES) put(src, `${c}/product_logo_${s}.png`, `png${s}`);
  put(src, `${c}/cron/google-chrome`, "cron script", 0o755);
  put(src, "usr/share/applications/google-chrome.desktop", DESKTOP_A);
  put(src, "usr/share/applications/com.google.Chrome.desktop", DESKTOP_B);
  put(src, "etc/cron.daily/placeholder", "x");
  mkdirSync(join(src, "usr/bin"), { recursive: true });
  symlinkSync("/etc/alternatives/google-chrome", join(src, "usr/bin/google-chrome-stable"));
  symlinkSync("/opt/google/chrome/google-chrome", join(src, "etc/cron.daily/google-chrome"));
  symlinkSync("/opt/google/chrome/google-chrome", join(src, "usr/bin/other"));
  return src;
}

function run(src, dest) {
  return spawnSync("python3", [stage, src, dest], { encoding: "utf8" });
}

function destFor() {
  const d = join(work, `ws${n++}`);
  mkdirSync(d);
  return join(d, "out");
}

function stageOk() {
  const src = makeSource();
  const dest = destFor();
  const r = run(src, dest);
  assert.equal(r.status, 0, r.stderr);
  return { src, dest };
}

function failsClean(src, dest, pattern) {
  const r = run(src, dest);
  assert.notEqual(r.status, 0);
  if (pattern) assert.match(r.stderr, pattern);
  assert.equal(existsSync(dest), false);
  assert.deepEqual(readdirSync(dirname(dest)), [], "no temporary leftovers");
}

const mode = (p) => lstatSync(p).mode & 0o7777;

test("valid tree yields only usr/ with relocated payload", () => {
  const { src, dest } = stageOk();
  assert.deepEqual(readdirSync(dest), ["usr"]);
  assert.deepEqual(readdirSync(join(dest, "usr")).sort(), ["bin", "lib", "share"]);
  const lib = join(dest, "usr/lib/google-chrome");
  const old = join(src, "opt/google/chrome");
  assert.deepEqual(readFileSync(join(lib, "chrome")), readFileSync(join(old, "chrome")));
  assert.equal(mode(join(lib, "chrome")), 0o755);
  assert.equal(mode(join(lib, "google-chrome")), 0o755);
  assert.equal(readFileSync(join(lib, "google-chrome"), "utf8"), readFileSync(join(old, "google-chrome"), "utf8"));
  assert.equal(readFileSync(join(lib, "locales/en-US.pak"), "utf8"), "en");
  assert.equal(mode(join(lib, "chrome_100_percent.pak")), 0o644);
  assert.equal(mode(join(lib, "WidevineCdm/_platform_specific/linux_x64/libwidevinecdm.so")), 0o755);
  assert.equal(existsSync(join(lib, "cron")), false);
});

test("only chrome-sandbox carries the setuid bit", () => {
  const { dest } = stageOk();
  const lib = join(dest, "usr/lib/google-chrome");
  assert.equal(lstatSync(join(lib, "chrome-sandbox")).isFile(), true);
  assert.equal(mode(join(lib, "chrome-sandbox")), 0o4755);
  const walk = (d) => readdirSync(d, { withFileTypes: true }).flatMap((e) => {
    const p = join(d, e.name);
    return e.isDirectory() ? walk(p) : [p];
  });
  const special = walk(join(dest, "usr")).filter((p) => lstatSync(p).mode & 0o7000);
  assert.deepEqual(special, [join(lib, "chrome-sandbox")]);
});

test("symlinks are relative and resolve to the relocated wrapper", () => {
  const { dest } = stageOk();
  const real = realpathSync(join(dest, "usr/lib/google-chrome/google-chrome"));
  for (const name of ["google-chrome-stable", "google-chrome"]) {
    const p = join(dest, "usr/bin", name);
    assert.equal(lstatSync(p).isSymbolicLink(), true);
    assert.equal(readlinkSync(p), "../lib/google-chrome/google-chrome");
    assert.equal(realpathSync(p), real);
  }
  assert.deepEqual(readdirSync(join(dest, "usr/bin")).sort(), ["google-chrome", "google-chrome-stable"]);
  for (const s of SIZES) {
    const p = join(dest, `usr/share/icons/hicolor/${s}x${s}/apps/google-chrome.png`);
    assert.equal(lstatSync(p).isSymbolicLink(), true);
    assert.equal(readlinkSync(p).startsWith("/"), false);
    assert.equal(realpathSync(p), realpathSync(join(dest, `usr/lib/google-chrome/product_logo_${s}.png`)));
    assert.equal(readFileSync(p, "utf8"), `png${s}`);
  }
});

test("desktop files are copied unchanged with intended actions and visibility", () => {
  const { dest } = stageOk();
  const a = readFileSync(join(dest, "usr/share/applications/google-chrome.desktop"), "utf8");
  const b = readFileSync(join(dest, "usr/share/applications/com.google.Chrome.desktop"), "utf8");
  assert.equal(a, DESKTOP_A);
  assert.equal(b, DESKTOP_B);
  assert.match(a, /^Exec=\/usr\/bin\/google-chrome-stable/m);
  assert.doesNotMatch(a, /NoDisplay=true/);
  assert.match(b, /^NoDisplay=true$/m);
  assert.match(b, /^Exec=\/usr\/bin\/google-chrome-stable/m);
  // every declared action exists and launches the stable wrapper path
  for (const text of [a, b]) {
    const declared = text.match(/^Actions=(.*)$/m)[1].split(";").filter(Boolean);
    assert.ok(declared.length > 0);
    for (const id of declared) {
      const sec = text.split(`[Desktop Action ${id}]\n`)[1];
      assert.ok(sec, `action ${id} defined`);
      assert.match(sec.split("\n\n")[0], /^Exec=\/usr\/bin\/google-chrome-stable( |$)/m);
    }
    for (const exec of text.match(/^Exec=.*$/gm)) assert.match(exec, /^Exec=\/usr\/bin\/google-chrome-stable( |$)/);
  }
  assert.match(a, /--incognito/);
  assert.doesNotMatch(a, /^NoDisplay=/m);
});

test("no opt, etc, cron or unrelated source links in output", () => {
  const { dest } = stageOk();
  assert.equal(existsSync(join(dest, "opt")), false);
  assert.equal(existsSync(join(dest, "etc")), false);
  assert.equal(existsSync(join(dest, "usr/bin/other")), false);
  assert.equal(existsSync(join(dest, "usr/lib/google-chrome/cron")), false);
});

test("a symlink or special file inside the excluded cron subtree is ignored", () => {
  const src = makeSource();
  symlinkSync("/etc/passwd", join(src, "opt/google/chrome/cron/evil"));
  const dest = destFor();
  assert.equal(run(src, dest).status, 0);
});

test("existing destination is rejected untouched", () => {
  const src = makeSource();
  const dest = destFor();
  mkdirSync(dest);
  writeFileSync(join(dest, "keep"), "k");
  assert.notEqual(run(src, dest).status, 0);
  assert.deepEqual(readdirSync(dest), ["keep"]);
});

test("existing symlink destination is rejected, target untouched", () => {
  const src = makeSource();
  const dest = destFor();
  const target = join(dirname(dest), "target");
  mkdirSync(target);
  symlinkSync(target, dest);
  assert.notEqual(run(src, dest).status, 0);
  assert.deepEqual(readdirSync(target), []);
  assert.equal(lstatSync(dest).isSymbolicLink(), true);
});

test("dangling symlink destination is rejected", () => {
  const src = makeSource();
  const dest = destFor();
  symlinkSync(join(dirname(dest), "nowhere"), dest);
  assert.notEqual(run(src, dest).status, 0);
  assert.equal(existsSync(join(dirname(dest), "nowhere")), false);
});

test("wrong argument count and nested destination are rejected", () => {
  const src = makeSource();
  assert.notEqual(spawnSync("python3", [stage, src], { encoding: "utf8" }).status, 0);
  const inside = join(src, "out");
  assert.notEqual(run(src, inside).status, 0);
  assert.equal(existsSync(inside), false);
});

const missing = [
  "opt/google/chrome/chrome",
  "opt/google/chrome/google-chrome",
  "opt/google/chrome/chrome-sandbox",
  "opt/google/chrome/product_logo_48.png",
  "usr/share/applications/google-chrome.desktop",
  "usr/share/applications/com.google.Chrome.desktop",
];
for (const rel of missing) {
  test(`missing required input ${rel} fails`, () => {
    const src = makeSource();
    rmSync(join(src, rel));
    failsClean(src, destFor());
  });
}

test("missing source directory fails", () => {
  failsClean(join(work, "does-not-exist"), destFor());
});

for (const bad of [0o755, 0o4750, 0o2755, 0o4777, 0o0000]) {
  test(`chrome-sandbox mode ${bad.toString(8)} fails`, () => {
    const src = makeSource();
    chmodSync(join(src, "opt/google/chrome/chrome-sandbox"), bad);
    failsClean(src, destFor(), /04755/);
  });
}

test("chrome-sandbox as a symlink fails", () => {
  const src = makeSource();
  const p = join(src, "opt/google/chrome/chrome-sandbox");
  rmSync(p);
  put(src, "elsewhere", "x", 0o4755);
  symlinkSync(join(src, "elsewhere"), p);
  failsClean(src, destFor());
});

test("setuid bit on any other file fails", () => {
  const src = makeSource();
  chmodSync(join(src, "opt/google/chrome/chrome"), 0o4755);
  failsClean(src, destFor());
});

test("symlink inside payload fails (escaping)", () => {
  const src = makeSource();
  symlinkSync("../../../../../../etc/passwd", join(src, "opt/google/chrome/locales/escape"));
  failsClean(src, destFor(), /symlink/);
});

test("absolute symlink inside payload fails", () => {
  const src = makeSource();
  symlinkSync("/opt/google/chrome/chrome", join(src, "opt/google/chrome/alias"));
  failsClean(src, destFor());
});

test("symlinked directory inside payload fails", () => {
  const src = makeSource();
  symlinkSync("locales", join(src, "opt/google/chrome/locales2"));
  failsClean(src, destFor());
});

test("FIFO inside payload fails", () => {
  const src = makeSource();
  const r = spawnSync("mkfifo", [join(src, "opt/google/chrome/pipe")]);
  assert.equal(r.status, 0);
  failsClean(src, destFor());
});

test("symlinked selected path components are not followed", () => {
  const src = makeSource();
  const real = join(dirname(src), "real-google");
  mkdirSync(real);
  rmSync(join(src, "opt/google"), { recursive: true });
  symlinkSync(real, join(src, "opt/google"));
  failsClean(src, destFor());
});

test("symlinked required desktop file is not followed", () => {
  const src = makeSource();
  const p = join(src, "usr/share/applications/google-chrome.desktop");
  rmSync(p);
  symlinkSync("/etc/hostname", p);
  failsClean(src, destFor());
});

test("symlinked product logo is not followed", () => {
  const src = makeSource();
  const p = join(src, "opt/google/chrome/product_logo_16.png");
  rmSync(p);
  symlinkSync("/etc/hostname", p);
  failsClean(src, destFor());
});

test("unreadable selected directory fails instead of being skipped", () => {
  const src = makeSource();
  const d = join(src, "opt/google/chrome/locales");
  chmodSync(d, 0o000);
  try {
    failsClean(src, destFor(), /cannot read payload|locales/);
  } finally {
    chmodSync(d, 0o755);
  }
});

test("symlink replacing the top-level cron directory is rejected", () => {
  const src = makeSource();
  const c = join(src, "opt/google/chrome/cron");
  rmSync(c, { recursive: true });
  symlinkSync("/etc", c);
  failsClean(src, destFor(), /cron/);
});

test("cron exclusion applies only to the top-level subtree", () => {
  const src = makeSource();
  put(src, "opt/google/chrome/locales/cron/x", "kept");
  const dest = destFor();
  assert.equal(run(src, dest).status, 0);
  assert.equal(readFileSync(join(dest, "usr/lib/google-chrome/locales/cron/x"), "utf8"), "kept");
});
