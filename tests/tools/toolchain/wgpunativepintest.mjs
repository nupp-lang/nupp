// Provisioning tests use synthetic archives. The conformance suite loads real GPU libraries.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { isMainThread, parentPort, Worker, workerData } from 'node:worker_threads';

import { hostTarget, provision } from '../../../scripts/wgpu-native.mjs';

const target = 'test-target';
const library = 'lib/test-library';
const libraryBytes = Buffer.from([0x4d, 0x5a, 0, 0xff, 0x0a, 0x0d, 0x0a, 0x1a]);

function digest(content) {
    return createHash('sha256').update(content).digest('hex');
}

function fixture(context) {
    const root = mkdtempSync(join(tmpdir(), 'nupp-wgpu-pin-test-'));
    context.after(() => rmSync(root, { recursive: true, force: true }));
    const cache = join(root, 'cache');
    const source = join(root, 'archives');
    const packaging = join(root, 'package');
    mkdirSync(join(root, 'scripts'));
    mkdirSync(source);
    const files = {
        [library]: libraryBytes,
        'include/webgpu/webgpu.h': 'synthetic header',
        'include/webgpu/wgpu.h': 'synthetic extension',
        'wgpu-native-meta/wgpu-native-git-tag': 'v-test\n',
    };
    for (const [name, content] of Object.entries(files)) {
        const path = join(packaging, name);
        mkdirSync(dirname(path), { recursive: true });
        writeFileSync(path, content);
    }
    const asset = 'wgpu-test.zip';
    const archive = join(source, asset);
    execFileSync('cmake', ['-E', 'tar', 'cf', archive, '--format=zip', ...Object.keys(files)], { cwd: packaging });
    const record = {
        asset,
        library,
        sha256: digest(readFileSync(archive)),
        files: Object.fromEntries(Object.entries(files).map(([name, content]) => [name, digest(content)])),
    };
    const pins = { version: 'v-test', targets: { [target]: record }, notices: {} };
    const args = [target, cache, source, true, root];
    const writePins = () => writeFileSync(join(root, 'scripts', 'wgpu-native.pins.json'), JSON.stringify(pins));
    writePins();
    return {
        archive,
        args,
        record,
        writePins,
        run: () => provision(...args),
        published: join(cache, 'wgpu-native', pins.version, `${target}-${record.sha256.slice(0, 16)}`, library),
    };
}

function runProducer(args) {
    return new Promise((resolve, reject) => {
        const worker = new Worker(new URL(import.meta.url), { workerData: args });
        worker.once('message', resolve);
        worker.once('error', reject);
        worker.once('exit', code => {
            if (code !== 0) reject(new Error(`producer exited with status ${code}`));
        });
    });
}

if (!isMainThread) {
    parentPort.postMessage(await provision(...workerData));
} else {
    test('verifies a new cache entry and uses it offline after the archive is removed', async context => {
        const setup = fixture(context);
        const path = await setup.run();
        assert.deepEqual(readFileSync(path), libraryBytes);
        rmSync(setup.archive);
        assert.equal(await setup.run(), path);
    });

    test('an archive with the wrong digest never publishes', async context => {
        const setup = fixture(context);
        writeFileSync(setup.archive, 'wrong digest');
        await assert.rejects(setup.run(), /refusing archive/);
        assert.equal(existsSync(setup.published), false);
    });

    test('a cached library must match its pin after a receipt is edited', async context => {
        const setup = fixture(context);
        const path = await setup.run();
        writeFileSync(path, 'changed contents');
        const receipt = join(dirname(dirname(path)), 'receipt.json');
        const edited = JSON.parse(readFileSync(receipt, 'utf8'));
        edited.files[library] = digest('changed contents');
        writeFileSync(receipt, JSON.stringify(edited));
        await assert.rejects(setup.run(), /corrupt wgpu-native cache entry/);
    });

    test('a mismatched header pin refuses the whole package', async context => {
        const setup = fixture(context);
        setup.record.files['include/webgpu/webgpu.h'] = '0'.repeat(64);
        setup.writePins();
        await assert.rejects(setup.run(), /pinned headers/);
        assert.equal(existsSync(setup.published), false);
    });

    test('reports an unknown target and an unavailable offline archive', async context => {
        const setup = fixture(context);
        await assert.rejects(provision('absent', ...setup.args.slice(1)), /no pinned binary/);
        rmSync(setup.archive);
        await assert.rejects(setup.run(), /offline/);
    });

    test('concurrent producers return the same complete verified package', async context => {
        const setup = fixture(context);
        const paths = await Promise.all([runProducer(setup.args), runProducer(setup.args), runProducer(setup.args)]);
        assert.deepEqual(paths, [setup.published, setup.published, setup.published]);
        assert.equal(await setup.run(), setup.published);
    });

    test('uses an ARM64 Windows artifact only for the native ARM64 toolchain', () => {
        assert.equal(hostTarget('win32', 'arm64', ''), 'x86_64-pc-windows-msvc');
        assert.equal(hostTarget('win32', 'arm64', 'aarch64-pc-windows-gnullvm'), 'aarch64-pc-windows-msvc');
        assert.equal(hostTarget('darwin', 'arm64'), 'aarch64-apple-darwin');
        assert.equal(hostTarget('linux', 'x86_64'), 'x86_64-unknown-linux-gnu');
    });
}
