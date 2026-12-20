#!/usr/bin/env node
// Run real WebGPU conformance with the installed native compiler.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { closeSync, createReadStream, mkdirSync, openSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { constants as systemConstants } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const windows = process.platform === 'win32';
const python = windows ? 'python' : 'python3';

function run(command, args, options = {}) {
    const result = spawnSync(command, args, { cwd: root, stdio: 'inherit', encoding: 'utf8', ...options });
    if (result.error) throw result.error;
    if (result.status === null) {
        return { ...result, status: -(systemConstants.signals[result.signal] ?? 1) };
    }
    return result;
}

function checked(command, args, options) {
    const result = run(command, args, options);
    if (result.status !== 0) throw new Error(`${command} exited with status ${result.status}`);
    return result;
}

async function sha256(path) {
    const digest = createHash('sha256');
    for await (const chunk of createReadStream(path)) digest.update(chunk);
    return digest.digest('hex');
}

function compileAbi(include, probe) {
    const args = ['-std=c11', '-Wall', '-Wextra', '-Werror', '-I', include, 'tests/fixtures/wgpu/abi.c', '-o', probe];
    if (process.env.NUPP_CC) {
        checked(process.env.NUPP_CC, args);
        return;
    }
    try {
        checked('cc', args);
    } catch (problem) {
        if (problem.code !== 'ENOENT') throw problem;
        checked('gcc', args);
    }
}

async function main() {
    const { values } = parseArgs({
        options: { cache: { type: 'string' }, receipt: { type: 'string' }, help: { type: 'boolean', short: 'h' } },
    });
    if (values.help) {
        process.stdout.write('Usage: node .github/scripts/test-wgpu-conformance.mjs [--cache PATH] [--receipt PATH]\n');
        return 0;
    }
    const receipt = resolve(values.receipt ?? join(root, 'build', 'wgpu-conformance', 'receipt.json'));
    const output = dirname(receipt);
    const times = {};
    checked(python, ['tests/tools/toolchain/wgpunativepintest.py']);

    let start = performance.now();
    const provision = ['scripts/wgpu-native'];
    if (values.cache) provision.push('--cache', resolve(values.cache));
    const libraryPath = checked(python, provision, { stdio: ['inherit', 'pipe', 'inherit'] }).stdout.trim();
    const provider = dirname(dirname(libraryPath));
    const library = realpathSync(libraryPath);
    const pins = JSON.parse(readFileSync(join(root, 'scripts', 'wgpu-native.pins.json'), 'utf8'));
    const pinned = Object.entries(pins.targets).find(([name, record]) =>
        basename(provider) === `${name}-${record.sha256.slice(0, 16)}`,
    );
    if (!pinned) throw new Error('the provisioned directory does not identify a pinned target');
    const [target, record] = pinned;
    times.wgpuProvisionMs = performance.now() - start;

    start = performance.now();
    checked('sh', ['scripts/core-cli', 'current']);
    const store = join(root, '.nupp', 'core-cli');
    const pair = join(store, readFileSync(join(store, 'current'), 'utf8').trim());
    const runtime = join(pair, windows ? 'runtime.exe' : 'runtime');
    const execution = {
        runtimeSha256: await sha256(runtime),
        compilerBundleSha256: await sha256(join(pair, 'compiler.bundle')),
        compiler: 'installed native core',
    };
    times.compilerSelectionMs = performance.now() - start;

    start = performance.now();
    mkdirSync(output, { recursive: true });
    const probe = join(output, windows ? 'abi.exe' : 'abi');
    compileAbi(join(provider, 'include', 'webgpu'), probe);
    const abi = join(output, 'abi.json');
    const descriptor = openSync(abi, 'w');
    try {
        checked(probe, [], { stdio: ['inherit', descriptor, 'inherit'] });
    } finally {
        closeSync(descriptor);
    }
    times.headerAbiProbeMs = performance.now() - start;

    const environment = {
        ...process.env,
        NUPP_CORE_AUTO_REBUILD: '0',
        NUPP_REQUIRE_GPU: '1',
        NUPP_WGPU_LIBRARY: library,
        NUPP_WGPU_ABI: abi,
    };
    start = performance.now();
    const result = run('sh', ['bin/nupp', 'run', '.github/scripts/wgpu-conformance.lua'], { env: environment });
    times.conformanceMs = performance.now() - start;
    const summary = {
        schemaVersion: 1,
        target,
        backend: environment.WGPU_BACKEND ?? null,
        wgpuVersion: pins.version,
        archiveSha256: record.sha256,
        ...execution,
        productionCWrapper: false,
        exitCode: result.status,
        phases: times,
    };
    writeFileSync(receipt, `${JSON.stringify(summary, null, 2)}\n`);
    process.stdout.write(`${JSON.stringify(summary)}\n`);
    return result.status;
}

try {
    process.exitCode = await main();
} catch (problem) {
    process.stderr.write(`wgpu-conformance: ${problem.message}\n`);
    process.exitCode = 1;
}
