import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, readdirSync, readlinkSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const mod = fileURLToPath(new URL('../shared/bootc-secure/tree/usr/lib/dracut/modules.d/91snosi-unlock-layout/', import.meta.url));
const select = (args, input) => spawnSync('sh', [join(mod, 'select'), ...args], { encoding: 'utf8', input });

test('only complete built-in layout records select the common prompt labels and maps', t => {
  const dir = mkdtempSync(join(tmpdir(), 'unlock-layout-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const hint = join(dir, 'hint');
  const expected = ['us|US', 'de|German (DE)', 'fr|French (FR)'];
  assert.deepEqual(readFileSync(join(mod, 'layouts'), 'utf8').trimEnd().split('\n'), expected);

  // Exercise the real module installer with a recording stand-in for
  // ckbcomp; only the input rows should produce maps.
  const out = join(dir, 'usr/lib/snosi/unlock-keyboard');
  const setup = spawnSync('bash', ['-ec', `
    inst_multiple() { :; }
    inst_script() { :; }
    inst_simple() { mkdir -p "$initdir/usr/lib/snosi/unlock-keyboard"; }
    ckbcomp() { printf '%s\\n' "$*"; }
    source "$moddir/module-setup.sh"
    install
  `], { env: { ...process.env, moddir: mod, initdir: dir, systemdsystemunitdir: '/usr/lib/systemd/system' }, encoding: 'utf8' });
  assert.equal(setup.status, 0, setup.stderr);
  for (const rule of ['10-console.rules', '90-console.rules']) {
    assert.equal(readlinkSync(join(dir, 'etc/udev/rules.d', rule)), '/dev/null');
  }
  assert.deepEqual(readdirSync(out).sort(), ['de.kmap', 'fr.kmap', 'us.kmap']);

  for (const row of expected) {
    const [id, label] = row.split('|');
    assert.equal(readFileSync(join(out, id + '.kmap'), 'utf8'), `-compact -model pc105 ${id}\n`);
    writeFileSync(hint, id + '\n');
    const parsed = select(['--parse', hint]);
    assert.equal(parsed.status, 0, parsed.stderr);
    assert.equal(parsed.stdout, id + '\n');
    assert.equal(select(['--describe', parsed.stdout.trim()]).stdout, `Startup keyboard: ${label}\n`);
    assert.equal(select(['--keyboard-config', parsed.stdout.trim()]).stdout,
      `XKBLAYOUT=${id}\nXKBMODEL=pc105\nXKBVARIANT=\nXKBOPTIONS=\n`);
  }

  for (const bad of ['', 'de', 'de\r\n', 'de\n\n', 'de\0\n', 'de\n\0', 'DE\n',
    'de:nodeadkeys\n', '../de\n', 'es\n', 'fr\nmore', 'fr\n'.repeat(1400)]) {
    writeFileSync(hint, bad);
    const parsed = select(['--parse', hint]);
    assert.equal(parsed.status, 1, JSON.stringify(bad.slice(0, 12)));
    assert.equal(parsed.stdout, '');
    assert.equal(select(['--describe', parsed.stdout]).stdout, 'Startup keyboard: US (fallback)\n');
  }
  assert.equal(select(['--parse', join(dir, 'missing')]).status, 1);
  assert.equal(select(['--keyboard-config', '']).stdout, 'XKBLAYOUT=us\nXKBMODEL=pc105\nXKBVARIANT=\nXKBOPTIONS=\n');
});

test('the ESP path comes from an exact EFI LoaderDevicePartUUID string read through a pipe', () => {
  const uuid = '01234567-89AB-CDEF-0123-456789ABCDEF';
  const valid = Buffer.concat([Buffer.from([7, 0, 0, 0]), Buffer.from(uuid + '\0', 'utf16le')]);
  assert.equal(select(['--esp-device'], valid).stdout, `/dev/disk/by-partuuid/${uuid.toLowerCase()}\n`);
  for (const invalid of [valid.subarray(0, -2), Buffer.concat([valid, Buffer.of(0)]),
    Buffer.concat([valid.subarray(0, 4), Buffer.from(uuid.replace('-', '/') + '\0', 'utf16le')])]) {
    assert.equal(select(['--esp-device'], invalid).status, 1);
  }
});
