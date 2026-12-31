// SPDX-License-Identifier: GPL-3.0-or-later
import assert from 'node:assert/strict';
import {chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, truncateSync, writeFileSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';

const read = path => readFileSync(path, 'utf8');
const videoWorker = 'shared/snow/tree/usr/libexec/snosi-video-thumbnailer';
const pdfWorker = 'shared/snow/tree/usr/libexec/snosi-pdf-thumbnailer';
const videoDescriptor = 'shared/snow/tree/usr/share/thumbnailers/snosi-video.thumbnailer';
const pdfDescriptor = 'shared/snow/tree/usr/share/thumbnailers/snosi-pdf.thumbnailer';
const hook = 'shared/snow/scripts/postinstall/files-thumbnails.postinst.chroot';
const refresh = 'shared/snow/tree/usr/libexec/snosi-thumbnail-cache-refresh';
const refreshUnit = 'shared/snow/tree/usr/lib/systemd/user/snosi-thumbnail-cache-refresh.service';

function fixture(t) {
    const root = mkdtempSync(join(tmpdir(), 'snow-thumbnails-'));
    t.after(() => rmSync(root, {recursive: true, force: true}));
    const bin = join(root, 'bin');
    const input = join(root, 'input');
    const output = join(root, 'thumbnail.png');
    mkdirSync(bin);
    writeFileSync(input, 'fixture');
    return {root, bin, input, output, marker: join(root, 'called')};
}

function run(t, worker, fake, extra = {}) {
    const f = fixture(t);
    const tool = worker === videoWorker ? 'ffmpegthumbnailer' : 'pdftocairo';
    const executable = join(f.bin, tool);
    writeFileSync(executable, fake.replaceAll('@MARKER@', f.marker));
    chmodSync(executable, 0o755);
    const result = spawnSync(worker, [f.input, f.output, '256'], {
        encoding: 'utf8',
        env: {...process.env, PATH: `${f.bin}:${process.env.PATH}`},
        ...extra,
    });
    return {f, result};
}

const videoSuccess = `#!/bin/sh
: > "@MARKER@"
while [ "$#" -gt 0 ]; do
    if [ "$1" = -o ]; then shift; printf png > "$1"; exit 0; fi
    shift
done
exit 2
`;
const pdfSuccess = `#!/bin/sh
: > "@MARKER@"
for arg do base=$arg; done
printf png > "\${base}.png"
`;

test('Snow selects the small non-viewer Debian providers on both suites', () => {
    const packages = read('shared/packages/snow/mkosi.conf');
    assert.match(packages, /^Packages=ffmpegthumbnailer\n\s+poppler-utils$/m);
    assert.match(packages, /^Packages=cups\n[\s\S]*?\s+cups-filters(?:\n|\s)/m);
    assert.doesNotMatch(packages, /^\s*(?:evince|papers)(?:\s|$)/m);
    for (const suite of ['trixie', 'forky'])
        assert.doesNotMatch(read(`shared/packages/snow/${suite}.conf`), /\b(?:evince|papers)\b/);
    assert.match(read('shared/composition/snow/mkosi.conf'),
        /^PostInstallationScripts=%D\/shared\/snow\/scripts\/postinstall\/files-thumbnails\.postinst\.chroot$/m);
});

test('the Files providers name the required MIME types and bounded workers', () => {
    const video = read(videoDescriptor);
    assert.match(video, /^TryExec=\/usr\/libexec\/snosi-video-thumbnailer$/m);
    assert.match(video, /^Exec=\/usr\/libexec\/snosi-video-thumbnailer %i %o %s$/m);
    assert.match(video, /^MimeType=video\/mp4;video\/quicktime;video\/webm$/m);
    const pdf = read(pdfDescriptor);
    assert.match(pdf, /^TryExec=\/usr\/libexec\/snosi-pdf-thumbnailer$/m);
    assert.match(pdf, /^Exec=\/usr\/libexec\/snosi-pdf-thumbnailer %i %o %s$/m);
    assert.match(pdf, /^MimeType=application\/pdf$/m);
    const postinstall = read(hook);
    assert.match(postinstall, /^video_descriptor=\/usr\/share\/thumbnailers\/ffmpegthumbnailer\.thumbnailer$/m);
    assert.match(postinstall, /\/usr\/libexec\/snosi-thumbnail-cache-refresh/);
    assert.match(postinstall, /\/usr\/lib\/systemd\/user\/snosi-thumbnail-cache-refresh\.service/);
    assert.match(postinstall, /rm -f -- "\$video_descriptor"/);
    assert.doesNotMatch(pdf, /application\/x-msvideo|video\//);
});

test('an existing account drops failed markers without dropping previews', t => {
    const root = mkdtempSync(join(tmpdir(), 'snow-thumbnail-cache-'));
    t.after(() => rmSync(root, {recursive: true, force: true}));
    const cache = join(root, '.cache', 'thumbnails');
    mkdirSync(join(cache, 'fail', 'gnome-thumbnail-factory'), {recursive: true});
    mkdirSync(join(cache, 'normal'), {recursive: true});
    writeFileSync(join(cache, 'fail', 'gnome-thumbnail-factory', 'failed.png'), 'failed');
    writeFileSync(join(cache, 'normal', 'good.png'), 'good');
    const result = spawnSync(refresh, [], {
        encoding: 'utf8', env: {...process.env, HOME: root, XDG_CACHE_HOME: join(root, '.cache')},
    });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(existsSync(join(cache, 'fail')), false);
    assert.equal(readFileSync(join(cache, 'normal', 'good.png'), 'utf8'), 'good');
    assert.match(read(refreshUnit), /^Before=graphical-session\.target$/m);
    assert.match(read(refreshUnit), /^WantedBy=graphical-session\.target$/m);
});

test('bounded workers emit a thumbnail only after a successful small decode', t => {
    for (const [worker, fake] of [[videoWorker, videoSuccess], [pdfWorker, pdfSuccess]]) {
        const {f, result} = run(t, worker, fake);
        assert.equal(result.status, 0, result.stderr);
        assert.equal(readFileSync(f.output, 'utf8'), 'png');
    }
});

test('broken decodes leave no output for Files to mistake for a preview', t => {
    const broken = '#!/bin/sh\nexit 2\n';
    for (const worker of [videoWorker, pdfWorker]) {
        const {f, result} = run(t, worker, broken);
        assert.notEqual(result.status, 0);
        assert.equal(existsSync(f.output), false);
    }
});

test('huge files are rejected before either decoder starts', t => {
    const cases = [[videoWorker, videoSuccess, 1024 * 1024 * 1024 + 1],
        [pdfWorker, pdfSuccess, 128 * 1024 * 1024 + 1]];
    for (const [worker, fake, bytes] of cases) {
        const f = fixture(t);
        truncateSync(f.input, bytes);
        const tool = worker === videoWorker ? 'ffmpegthumbnailer' : 'pdftocairo';
        const executable = join(f.bin, tool);
        writeFileSync(executable, fake.replaceAll('@MARKER@', f.marker));
        chmodSync(executable, 0o755);
        const result = spawnSync(worker, [f.input, f.output, '256'], {
            encoding: 'utf8', env: {...process.env, PATH: `${f.bin}:${process.env.PATH}`},
        });
        assert.notEqual(result.status, 0);
        assert.equal(existsSync(f.marker), false);
        assert.equal(existsSync(f.output), false);
    }
});
