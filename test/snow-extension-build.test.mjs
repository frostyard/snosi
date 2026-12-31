// SPDX-License-Identifier: LGPL-2.1-or-later
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";

const src = fileURLToPath(new URL("../", import.meta.url));
const logoSchemaId = "org.gnome.shell.extensions.logo-menu";
const logoSchema = `${logoSchemaId}.gschema.xml`;
const logoXml = `<schemalist><schema id="${logoSchemaId}" path="/org/gnome/shell/extensions/Logo-menu/">
  <key type="s" name="menu-button-terminal"><default>"ptyxis --new-window"</default></key>
</schema></schemalist>\n`;
const po = (lang, msgid, msgstr) => `msgid ""
msgstr ""
"Content-Type: text/plain; charset=UTF-8\\n"
"Language: ${lang}\\n"

msgid "${msgid}"
msgstr "${msgstr}"
`;

for (const [key, archiveName, uuid] of [
  ["hotedge", "hotedge", "hotedge@jonathan.jdoda.ca"],
  ["logomenu", "Logomenu", "logomenu@aryan_k"],
]) {
  test(`Snow installs ${key} without its .github tree`, (t) => {
    const tmp = mkdtempSync(join(tmpdir(), "snow-extension-test-"));
    t.after(() => rmSync(tmp, { recursive: true, force: true }));
    const archiveRoot = `${archiveName}-fixture`;
    const fixture = join(tmp, archiveRoot);
    mkdirSync(join(fixture, ".github/workflows"), { recursive: true });
    writeFileSync(join(fixture, ".github/workflows/ci.yml"), "# build only\n");
    writeFileSync(join(fixture, "extension.js"), "// runtime code\n");
    if (key === "logomenu") {
      mkdirSync(join(fixture, "schemas"));
      writeFileSync(join(fixture, "schemas", logoSchema), logoXml);
      writeFileSync(join(fixture, "schemas/gschemas.compiled"), "stale compiled schema\n");
      mkdirSync(join(fixture, "po"));
      writeFileSync(join(fixture, "po/de.po"), po("de", "Terminal", "Terminal (de)"));
      writeFileSync(join(fixture, "po/pt_BR.po"), po("pt_BR", "Terminal", "Terminal (pt_BR)"));
    }
    const archive = join(tmp, "fixture.tar.gz");
    execFileSync("tar", ["-czf", archive, "-C", tmp, archiveRoot]);
    const checksums = join(tmp, "checksums.json");
    writeFileSync(checksums, JSON.stringify({
      [key]: {
        url: pathToFileURL(archive).href,
        sha256: createHash("sha256").update(readFileSync(archive)).digest("hex"),
      },
    }));

    const dest = join(tmp, "dest");
    execFileSync("bash", [join(src, `shared/snow/scripts/build/${key}.chroot`)], {
      env: { ...process.env, SRCDIR: src, DESTDIR: dest, CHECKSUMS_FILE: checksums },
    });
    const installed = join(dest, "usr/share/gnome-shell/extensions", uuid);
    assert.equal(readFileSync(join(installed, "extension.js"), "utf8"), "// runtime code\n");
    assert.ok(!existsSync(join(installed, ".github")), `${uuid} ships .github`);
    if (key === "logomenu") {
      assert.equal(readFileSync(join(dest, "usr/share/glib-2.0/schemas", logoSchema), "utf8"), logoXml);
      const terminal = execFileSync("gsettings", ["--schemadir", join(installed, "schemas"),
        "get", logoSchemaId, "menu-button-terminal"], {
        env: { ...process.env, GSETTINGS_BACKEND: "memory" }, encoding: "utf8",
      });
      assert.equal(terminal.trim(), "'ptyxis --new-window'");
      for (const [lang, translated] of [["de", "Terminal (de)"], ["pt_BR", "Terminal (pt_BR)"]]) {
        const mo = join(installed, "locale", lang, "LC_MESSAGES", "logo-menu.mo");
        assert.ok(existsSync(mo), `missing ${lang} translation`);
        const text = execFileSync("msgunfmt", [mo], { encoding: "utf8" });
        assert.ok(text.includes(`msgstr "${translated}"`), text);
      }
    }
  });
}
