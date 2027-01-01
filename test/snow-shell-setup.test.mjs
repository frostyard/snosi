import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, lstatSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const tree = new URL('../shared/snow/tree/', import.meta.url);
const ids = ['10-starship', '11-starship-icons', '20-bat', '25-eza', '26-eza-icons', '30-zoxide', '40-fzf', '85-direnv', '90-atuin'];
const files = new URL('usr/share/snow/shell/', tree);
for (const shell of ['bash', 'zsh', 'fish']) {
  test(`Snow ships only the ordered, opt-in ${shell} snippets`, () => {
    const dir = new URL(`${shell}/`, files);
    assert.deepEqual(readdirSync(dir).sort(), [...ids, 'load'].map(id => `${id}.${shell}`));
    for (const id of [...ids, 'load']) {
      const path = new URL(`${id}.${shell}`, dir);
      assert.ok(lstatSync(path).isFile(), `${path} must be a shipped file, not a link`);
      if (shell === 'bash') execFileSync('bash', ['-n', fileURLToPath(path)]);
    }
    const load = readFileSync(new URL(`load.${shell}`, dir), 'utf8');
    assert.ok(load.includes(ids.join(' ')));
    assert.ok(load.includes(`/usr/share/snow/shell/${shell}/`));
    assert.match(load, /\/usr\/bin\/readlink/);
    assert.match(load, shell === 'fish' ? /status is-interactive/ : /EUID != 0/);
    assert.doesNotMatch(load, /\b(eval|sudo|pkexec)\b/);
  });
}

const zshProbe = spawnSync('sh', ['-c', 'command -v zsh'], { encoding: 'utf8' });
const zsh = zshProbe.status === 0 ? zshProbe.stdout.trim() : '';
const zshSkip = zsh ? false : 'zsh is not installed';

function withShellStubs(run) {
  const dir = mkdtempSync(join(tmpdir(), 'snow-shell-'));
  const stubs = join(dir, 'stubs');
  mkdirSync(stubs);
  for (const [name, body] of [
    ['zoxide', 'printf "__snow_test_zoxide=loaded\\n"'],
    ['bat', 'exit 0'],
    ['eza', 'exit 0'],
  ]) {
    const path = join(stubs, name);
    writeFileSync(path, `#!/bin/sh\n${body}\n`);
    chmodSync(path, 0o755);
  }
  try {
    run(dir, stubs);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function runZsh(dir, stubs, script) {
  const path = join(dir, 'run.zsh');
  writeFileSync(path, script);
  const result = spawnSync(zsh, ['-f', path], {
    encoding: 'utf8',
    env: { ...process.env, HOME: dir, ZDOTDIR: dir, PATH: `${stubs}:/usr/bin:/bin` },
  });
  assert.equal(result.error, undefined);
  assert.equal(result.status, 0, result.stderr);
  return result;
}

const zshDir = new URL('usr/share/snow/shell/zsh/', tree);
const globalAliasValues = ['|', '&& (', ';', '>', 'two words'];

for (const [id, word] of [['30-zoxide', 'z'], ['30-zoxide', 'zi'], ['20-bat', 'cat'], ['25-eza', 'ls']]) {
  test(`Snow's Zsh ${id} snippet tolerates a user's global ${word} alias`, { skip: zshSkip }, () => {
    const snippet = fileURLToPath(new URL(`${id}.zsh`, zshDir)).replaceAll("'", "'\\''");
    withShellStubs((dir, stubs) => {
      for (const value of globalAliasValues) {
        const result = runZsh(dir, stubs, `alias -g ${word}='${value}'
source '${snippet}'
print -r -- "source-rc:$?"
print -r -- "value:\${galiases[${word}]-missing}"
print -r -- "regular:\${aliases[${word}]-missing}"
print -r -- "zoxide:\${__snow_test_zoxide-missing}"
`);
        const lines = result.stdout.trim().split('\n');
        assert.equal(result.stderr, '', `unexpected error with ${word}='${value}'`);
        assert.ok(lines.includes('source-rc:0'), `source failed with ${word}='${value}'`);
        assert.ok(lines.includes(`value:${value}`), `${word} alias changed to ${lines.join(' | ')}`);
        assert.ok(lines.includes('regular:missing'), `created an alias for ${word}`);
        assert.ok(lines.includes('zoxide:missing'), `loaded zoxide over ${word}='${value}'`);
      }
    });
  });
}

test("Snow's Zsh snippets load their tools when no alias is set", { skip: zshSkip }, () => {
  withShellStubs((dir, stubs) => {
    for (const [id, word, regular, zoxide] of [
      ['30-zoxide', 'z', 'missing', 'loaded'],
      ['20-bat', 'cat', 'bat', 'missing'],
      ['25-eza', 'ls', 'eza', 'missing'],
    ]) {
      const snippet = fileURLToPath(new URL(`${id}.zsh`, zshDir)).replaceAll("'", "'\\''");
      const result = runZsh(dir, stubs, `source '${snippet}'
print -r -- "source-rc:$?"
print -r -- "regular:\${aliases[${word}]-missing}"
print -r -- "zoxide:\${__snow_test_zoxide-missing}"
`);
      const lines = result.stdout.trim().split('\n');
      assert.equal(result.stderr, '', `unexpected error from ${id}`);
      assert.ok(lines.includes('source-rc:0'), `${id} source failed`);
      assert.ok(lines.includes(`regular:${regular}`), `${id} alias was ${lines.join(' | ')}`);
      assert.ok(lines.includes(`zoxide:${zoxide}`), `${id} zoxide was ${lines.join(' | ')}`);
    }
  });
});

// Use the documented setup line and the shipped loader/snippets with their
// image path relocated into the fixture. The font check alone is stubbed here.
const imageShell = '/usr/share/snow/shell';
const spec = readFileSync(new URL('../docs/specs/shell-setup.md', import.meta.url), 'utf8');
for (const shell of ['bash', 'zsh', 'fish']) {
  const probe = spawnSync('sh', ['-c', `command -v ${shell}`], { encoding: 'utf8' });
  const binary = probe.status === 0 ? probe.stdout.trim() : '';
  const skip = !binary ? `${shell} is not installed` : process.getuid() === 0 && 'requires a non-root shell';
  const base = ['10-starship', '25-eza'];
  const icons = ['11-starship-icons', '26-eza-icons'];
  for (const [name, options, config, listing] of [
    ['all choices but no setup line', { noLine: true }, '', 'personal ls'],
    ['base choices only', { selected: base }, 'starship.toml', 'eza'],
    ['base and icon choices', {}, 'starship-icons.toml', 'eza --icons=auto'],
    ['no verified font', { noFont: true }, 'starship.toml', 'eza'],
    ['no base choices', { selected: icons }, '', 'personal ls'],
    ['wrong icon links', { wrongTargets: true }, 'starship.toml', 'eza'],
    ['personal config path with a stale marker', { configPath: true }, 'mine.toml', 'eza --icons=auto'],
    ['personal config and alias', { personal: true }, '', 'my listing'],
    ['personal settings after the setup line', { after: true }, 'mine.toml', 'my listing'],
    ['inherited icons and an invalid font', { inherited: true, noFont: true }, 'starship.toml', 'eza'],
    ['inherited icons with no base choice', { inherited: true, selected: icons }, 'starship.toml', 'personal ls'],
    ['inherited icons with a personal config', { inherited: true, personal: true }, '', 'my listing'],
  ]) {
    test(`${shell} setup line: ${name}`, { skip }, () => withShellStubs((dir, stubs) => {
      const configDir = join(dir, '.config');
      const snippets = join(dir, 'image-shell');
      const links = join(configDir, 'snow', 'shell', `${shell}.d`);
      mkdirSync(links, { recursive: true });
      mkdirSync(join(snippets, shell), { recursive: true });
      mkdirSync(join(configDir, 'fish'));
      for (const id of [...ids, 'load']) {
        const rel = `${shell}/${id}.${shell}`;
        writeFileSync(join(snippets, rel), readFileSync(new URL(rel, files), 'utf8').replaceAll(imageShell, snippets));
      }
      for (const id of options.selected ?? [...base, ...icons]) {
        const target = options.wrongTargets && icons.includes(id) ? `${snippets}/../image-shell/${shell}/${id}.${shell}` : join(snippets, shell, `${id}.${shell}`);
        symlinkSync(target, join(links, `${id}.${shell}`));
      }
      writeFileSync(join(snippets, 'terminal-nerd-font'), `#!/bin/sh\nexit ${options.noFont ? 1 : 0}\n`, { mode: 0o755 });
      writeFileSync(join(stubs, 'starship'), '#!/bin/sh\nexit 0\n', { mode: 0o755 });
      writeFileSync(join(stubs, 'eza'), '#!/bin/sh\nprintf "eza%s\\n" "${*:+ $*}"\n', { mode: 0o755 });
      if (options.personal) writeFileSync(join(configDir, 'starship.toml'), 'personal');
      const personalAlias = "alias ls='echo my listing'\n";
      const configSet = shell === 'fish' ? 'set -gx STARSHIP_CONFIG mine.toml' : 'export STARSHIP_CONFIG=mine.toml';
      const rc = join(dir, { bash: '.bashrc', zsh: '.zshrc', fish: '.config/fish/config.fish' }[shell]);
      const line = spec.split('```' + shell + '\n')[1].split('\n')[0].replaceAll(imageShell, snippets);
      const rcText = (options.personal ? personalAlias : '') + (options.noLine ? '' : `${line}\n`)
        + (options.after ? `${configSet}\n${personalAlias}${line}\n` : '');
      writeFileSync(rc, rcText);
      const env = { HOME: dir, ZDOTDIR: dir, XDG_CONFIG_HOME: configDir, PATH: `${stubs}:/usr/bin:/bin`, TERM: 'dumb' };
      if (options.inherited) Object.assign(env, { __SNOW_STARSHIP_FALLBACK: '1', STARSHIP_CONFIG: join(snippets, 'starship-icons.toml') });
      if (options.configPath) Object.assign(env, { __SNOW_STARSHIP_FALLBACK: '1', STARSHIP_CONFIG: 'mine.toml' });
      const setupArgs = { bash: ['--noprofile', '--rcfile', rc], zsh: ['-d'], fish: [] }[shell];
      const result = spawnSync(binary, [...setupArgs, '-i', '-c', `printf 'config:%s\\n' "$STARSHIP_CONFIG"\nls`], {
        env, cwd: dir, encoding: 'utf8', timeout: 5000,
      });
      assert.equal(result.error, undefined);
      assert.equal(result.status, 0, result.stderr);
      const [configLine, ...lsOutput] = result.stdout.trim().split('\n');
      assert.equal(configLine.replace(`config:${snippets}/`, 'config:'), `config:${config}`);
      if (listing === 'personal ls') {
        assert.ok(lsOutput.includes('stubs'), result.stdout);
      } else {
        assert.deepEqual(lsOutput, [listing]);
      }
      assert.equal(readFileSync(rc, 'utf8'), rcText);
    }));
  }
}

// Run the helper logic with isolated settings and font inventories. The
// bubblewrap stub checks that the real helper requests a read-only mount.
test('terminal-nerd-font checks the terminal, settings and installed Nerd Font family', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'snow-nerd-font-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const readSettings = join(dir, 'gsettings');
  const readFonts = join(dir, 'bwrap');
  writeFileSync(readSettings, `#!/bin/sh
case "$*" in
  'get org.gnome.Ptyxis use-system-font') test -n "$PTYXIS" && printf '%s\\n' "$PTYXIS" ;;
  'get org.frostyard.Igloo use-system-font') test -n "$IGLOO" && printf '%s\\n' "$IGLOO" ;;
  'get org.gnome.desktop.interface monospace-font-name') printf "'%s'\\n" "$MONO" ;;
  *) exit 2 ;;
esac
`, { mode: 0o755 });
  writeFileSync(readFonts, `#!/bin/sh
[ "$*" = '--ro-bind / / -- /usr/bin/fc-list --format=%{family}\\n :spacing=100' ] || exit 2
printf '%s\\n' "$FAMILIES"
exit "\${FONT_EXIT:-0}"
`, { mode: 0o755 });
  const asset = new URL('terminal-nerd-font', files);
  assert.ok(lstatSync(asset).mode & 0o111, 'helper must be executable on the image');
  const helper = join(dir, 'terminal-nerd-font');
  writeFileSync(helper, readFileSync(asset, 'utf8')
    .replaceAll('/usr/bin/gsettings', readSettings).replace('/usr/bin/bwrap', readFonts), { mode: 0o755 });
  const font = 'FiraCode Nerd Font Mono';
  const defaults = { PTYXIS_PROFILE: 'default', PTYXIS: '', IGLOO: 'true', MONO: `${font} 11`, FAMILIES: `Other Mono,${font}` };
  for (const [name, overrides, status] of [
    ['Forky, Igloo schema only', {}, 0],
    ['fractional size', { MONO: `${font} 13.5` }, 0],
    ['family without a size', { MONO: font }, 0],
    ['Pango Semi-Bold', { MONO: `${font} Semi-Bold 11` }, 0],
    ['Pango Bold with overlapping families', { MONO: 'X Nerd Font Mono Bold 11', FAMILIES: 'X Nerd Font\nX Nerd Font Mono' }, 0],
    ['prefix must end at a space', { MONO: 'X Nerd FontMono Bold 11', FAMILIES: 'X Nerd Font' }, 1],
    ['non-Nerd family prefix', { FAMILIES: 'FiraCode' }, 1],
    ['Trixie, Ptyxis schema only', { PTYXIS: 'true', IGLOO: '' }, 0],
    ['one terminal overrides its font', { PTYXIS: 'false' }, 1],
    ['no terminal schemas', { IGLOO: '' }, 1],
    ['unknown terminal', { PTYXIS_PROFILE: '' }, 1],
    ['desktop uses another font', { MONO: 'Other Mono 11' }, 1],
    ['font scan fails after a matching entry', { FONT_EXIT: '1' }, 1],
    ['only a similar font is installed', { FAMILIES: `${font} Other` }, 1],
  ]) {
    await t.test(name, () => {
      const result = spawnSync(helper, { env: { ...defaults, ...overrides }, encoding: 'utf8', timeout: 5000 });
      assert.equal(result.error, undefined);
      assert.equal(result.status, status, result.stderr);
    });
  }
});
