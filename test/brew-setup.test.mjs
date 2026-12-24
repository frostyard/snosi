// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import {
  copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync,
  readlinkSync, rmSync, statSync, symlinkSync, writeFileSync,
} from "node:fs";
import { basename, join } from "node:path";
import { tmpdir } from "node:os";
import { test } from "node:test";

for (const product of ["snow", "floe"]) {
  test(`${product}: brew setup retries an interrupted copy`, (t) => {
    const unit = readFileSync(new URL(
      `../shared/${product}/tree/usr/lib/systemd/system/brew-setup.service`,
      import.meta.url), "utf8");
    const root = mkdtempSync(join(tmpdir(), "snosi-brew-setup-"));
    t.after(() => rmSync(root, { recursive: true, force: true }));
    const path = (absolute) => join(root, absolute);
    const prefix = path("/var/home/linuxbrew/.linuxbrew");
    const marker = path("/etc/.linuxbrew");
    const archive = path("/usr/share/homebrew.tar.zst");
    const source = path("/source/home/linuxbrew/.linuxbrew");
    mkdirSync(source + "/Homebrew/bin", { recursive: true });
    mkdirSync(source + "/bin");
    mkdirSync(path("/usr/share"), { recursive: true });
    mkdirSync(path("/etc"));
    writeFileSync(source + "/Homebrew/bin/brew", "brew fixture\n", { mode: 0o755 });
    writeFileSync(source + "/Homebrew/README.md", "complete tree\n");
    symlinkSync("../Homebrew/bin/brew", source + "/bin/brew");
    execFileSync("tar", ["-cf", archive, "-C", path("/source"), "home"]);

    let chowned;
    function run({ interrupt = false, beforePublish = () => {} } = {}) {
      // Model the unit's path conditions and run its unquoted ExecStart lines
      // in order. Run from an installed boot, not the live environment.
      for (const [, negated, name] of unit.matchAll(/^ConditionPathExists=(!?)(\/\S+)$/gm)) {
        if (existsSync(path(name)) === Boolean(negated)) return "skipped";
      }
      for (const [, command] of unit.matchAll(/^ExecStart=(.*)$/gm)) {
        const [exe, ...args] = command.split(/\s+/).map((arg, i) =>
          i > 0 && arg.startsWith("/") ? path(arg) : arg);
        const tool = basename(exe);
        if (tool === "cp" && interrupt) {
          // Simulate cp being killed after creating the destination and
          // copying one file, without running any further unit steps.
          const [src, dest] = args.slice(-2);
          const partial = join(dest, basename(src));
          mkdirSync(partial + "/Homebrew", { recursive: true });
          copyFileSync(src + "/Homebrew/README.md", partial + "/Homebrew/README.md");
          writeFileSync(partial + "/stale", "from failed copy\n");
          return "interrupted";
        }
        if (tool === "chown") {
          assert.ok(args.includes("1000:1000"));
          assert.equal(existsSync(prefix), false, "chown must precede publication");
          chowned = statSync(args.at(-1)); // Record ownership step without root.
          continue;
        }
        if (tool === "sync") continue; // No power-loss emulation in this fixture.
        if (tool === "mv") beforePublish();
        // The fixture archive is uncompressed so no zstd dependency is needed.
        execFileSync(exe, tool === "tar" ? args.filter((arg) => arg !== "--zstd") : args);
      }
      return "complete";
    }

    assert.equal(run({ interrupt: true }), "interrupted");
    const exposedDuringCopy = existsSync(prefix);
    assert.equal(existsSync(marker), false);
    rmSync(path("/tmp"), { recursive: true, force: true }); // Fresh boot's tmp.
    assert.equal(run(), "complete", "a partial copy must not block the next boot");
    assert.equal(exposedDuringCopy, false, "the final path must not expose a partial tree");
    assert.equal(readFileSync(prefix + "/bin/brew", "utf8"), "brew fixture\n");
    assert.equal(readlinkSync(prefix + "/bin/brew"), "../Homebrew/bin/brew");
    assert.equal(readFileSync(prefix + "/Homebrew/README.md", "utf8"), "complete tree\n");
    assert.equal(existsSync(prefix + "/stale"), false, "stale staging is cleared on retry");
    const installed = statSync(prefix);
    assert.equal(installed.dev, chowned?.dev);
    assert.equal(installed.ino, chowned?.ino, "the chowned tree is renamed, not copied");
    assert.equal(existsSync(marker), true);

    // An existing install without a marker must still be left alone.
    rmSync(marker);
    writeFileSync(prefix + "/user-package", "keep me\n");
    assert.equal(run(), "skipped");
    assert.equal(readFileSync(prefix + "/user-package", "utf8"), "keep me\n");
    assert.equal(existsSync(marker), false);

    // A prefix created after the condition check must not be replaced either.
    rmSync(prefix, { recursive: true });
    rmSync(path("/tmp"), { recursive: true, force: true });
    let appeared;
    assert.throws(() => run({ beforePublish: () => {
      mkdirSync(prefix);
      appeared = statSync(prefix).ino;
    } }), (err) => err.status === 1);
    assert.equal(statSync(prefix).ino, appeared);
    assert.equal(existsSync(prefix + "/bin"), false);
    assert.equal(existsSync(marker), false);
  });
}
