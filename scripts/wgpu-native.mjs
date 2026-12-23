#!/usr/bin/env node
// Fetch the pinned WebGPU C library and matched headers without a compiler build.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { closeSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, openSync, readFileSync, realpathSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { dirname, isAbsolute, join, posix, resolve, win32 } from 'node:path';
import { machine as hostMachine } from 'node:os';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const winnerWaitTries = 40;
const winnerWaitMs = 250;
const windowsArm64 = 'aarch64-pc-windows-gnullvm';

export function hostTarget(system = process.platform, machine = hostMachine(), target = process.env.NUPP_NATIVE_TARGET) {
    if (system === 'win32') return target === windowsArm64 ? 'aarch64-pc-windows-msvc' : 'x86_64-pc-windows-msvc';
    const arch = { arm64: 'aarch64', aarch64: 'aarch64', amd64: 'x86_64', x86_64: 'x86_64' }[machine];
    const suffix = { darwin: 'apple-darwin', linux: 'unknown-linux-gnu' }[system];
    if (!arch || !suffix) throw new Error(`wgpu-native has no pinned binary for ${system}/${machine}`);
    return `${arch}-${suffix}`;
}

function cacheHome(project) {
    if (process.env.NUPP_TOOLCHAIN_DIR) return resolve(process.env.NUPP_TOOLCHAIN_DIR);
    const common = spawnSync('git', ['-C', project, 'rev-parse', '--git-common-dir'], { encoding: 'utf8' });
    if (common.status !== 0) return join(project, 'build', 'toolchain');
    return join(dirname(realpathSync(resolve(project, common.stdout.trim()))), '.nupp-cache', 'toolchain');
}

function sha256(bytes) {
    return createHash('sha256').update(bytes).digest('hex');
}

function fileDigest(path) {
    return sha256(readFileSync(path));
}

function valid(directory, expected) {
    try {
        return Object.entries(expected).every(([name, hash]) => fileDigest(join(directory, name)) === hash);
    } catch (problem) {
        if (typeof problem.code !== 'string') throw problem;
        return false;
    }
}

function archiveMember(name) {
    if (!name || posix.isAbsolute(name) || win32.isAbsolute(name) || /[:\\*?\[\]]/.test(name)
        || name.split('/').includes('..')) {
        throw new Error('invalid pinned archive path');
    }
    return name;
}

function command(program, args, stdio) {
    const result = spawnSync(program, args, { stdio });
    if (result.error) throw result.error;
    if (result.status !== 0) throw new Error(`${program} could not complete the WGPU archive operation`);
}

async function cachedArchive(archive, expected) {
    for (let attempt = 0; attempt < winnerWaitTries; attempt++) {
        try {
            const bytes = readFileSync(archive);
            return sha256(bytes) === expected ? bytes : undefined;
        } catch (problem) {
            if (problem.code === 'ENOENT') return undefined;
            if (problem.code !== 'EPERM' && problem.code !== 'EACCES' && problem.code !== 'EBUSY') throw problem;
            await delay(winnerWaitMs);
        }
    }
    return undefined;
}

function publishArchive(archive, bytes, working) {
    const pending = join(working, 'cache.zip');
    writeFileSync(pending, bytes);
    try {
        renameSync(pending, archive);
    } catch (problem) {
        if (typeof problem.code !== 'string') throw problem;
        // Another producer may already be reading or replacing the same archive.
    }
}

function extractFile(archive, name, destination) {
    const output = join(destination, archiveMember(name));
    mkdirSync(dirname(output), { recursive: true });
    const descriptor = openSync(output, 'wx');
    try {
        const stdio = ['ignore', descriptor, 'inherit'];
        if (process.platform === 'win32') {
            // The Windows runner lacks unzip. Git Bash's tar cannot read ZIP,
            // so stream the pinned member with the system copy of bsdtar.
            // Worker threads read environment keys case-sensitively.
            const windows = process.env.SystemRoot ?? process.env.SYSTEMROOT ?? 'C:/Windows';
            const tar = join(windows, 'System32', 'tar.exe');
            command(tar, ['-xOf', archive, '--', name], stdio);
        } else {
            command('unzip', ['-p', archive, name], stdio);
        }
    } finally {
        closeSync(descriptor);
    }
    return fileDigest(output);
}

function isFile(path) {
    try {
        return statSync(path).isFile();
    } catch (problem) {
        if (problem.code !== 'ENOENT') throw problem;
        return false;
    }
}

export async function provision(target, cache, source, offline, project = root) {
    const pins = JSON.parse(readFileSync(join(project, 'scripts', 'wgpu-native.pins.json'), 'utf8'));
    const record = pins.targets[target];
    if (!Object.hasOwn(pins.targets, target)) throw new Error(`wgpu-native has no pinned binary for ${target}`);
    const expected = { ...record.files };
    for (const [name, hash] of Object.entries(pins.notices)) expected[`notices/${name}`] = hash;
    const namespace = resolve(cache, 'wgpu-native', pins.version);
    const destination = join(namespace, `${target}-${record.sha256.slice(0, 16)}`);
    const library = join(destination, archiveMember(record.library));
    if (valid(destination, expected)) return library;
    if (existsSync(destination)) throw new Error(`corrupt wgpu-native cache entry: ${destination}; refusing to load it`);

    mkdirSync(namespace, { recursive: true });
    const working = mkdtempSync(join(namespace, '.wgpu-'));
    try {
        const archive = join(namespace, archiveMember(record.asset));
        let bytes = await cachedArchive(archive, record.sha256);
        if (!bytes) {
            const candidate = source && join(source, record.asset);
            if (candidate && isFile(candidate)) {
                bytes = readFileSync(candidate);
            } else if (offline) {
                throw new Error(`offline: provide the pinned ${record.asset} in NUPP_HOST_SOURCE_DIR`);
            } else {
                const base = process.env.NUPP_HOST_SOURCE_BASE_URL ?? `https://github.com/gfx-rs/wgpu-native/releases/download/${pins.version}`;
                const download = join(working, 'download.zip');
                process.stderr.write(`wgpu-native: fetching ${record.asset}\n`);
                command('curl', ['--fail', '--silent', '--show-error', '--location', '--max-time', '90', '--output', download, '--', `${base.replace(/\/+$/, '')}/${record.asset}`], 'inherit');
                bytes = readFileSync(download);
            }
            const found = sha256(bytes);
            if (found !== record.sha256) throw new Error(`wgpu-native digest ${found}, expected ${record.sha256}; refusing archive`);
            publishArchive(archive, bytes, working);
        }
        // Extract the verified private copy so another producer can replace its cache entry.
        const verified = join(working, 'verified.zip');
        writeFileSync(verified, bytes);
        const staging = join(working, 'package');
        const files = {};
        const tagPath = 'wgpu-native-meta/wgpu-native-git-tag';
        for (const name of [record.library, 'include/webgpu/webgpu.h', 'include/webgpu/wgpu.h', tagPath]) {
            files[name] = extractFile(verified, name, staging);
        }
        const tag = readFileSync(join(staging, tagPath), 'utf8').trim();
        if (tag !== pins.version) throw new Error(`wgpu-native archive identifies ${tag}, expected ${pins.version}`);
        for (const [name, hash] of Object.entries(pins.notices)) {
            const notice = join(project, 'notices', archiveMember(name));
            if (fileDigest(notice) !== hash) throw new Error(`wgpu-native notice drift: ${name}`);
            const relative = `notices/${name}`;
            const output = join(staging, relative);
            mkdirSync(dirname(output), { recursive: true });
            copyFileSync(notice, output);
            files[relative] = hash;
        }
        if (Object.keys(files).length !== Object.keys(expected).length || Object.entries(files).some(([name, hash]) => hash !== expected[name])) {
            throw new Error('wgpu-native extracted files do not match the pinned headers/library/notices');
        }
        writeFileSync(join(staging, 'receipt.json'), `${JSON.stringify({ version: pins.version, target, archiveSha256: record.sha256, files }, null, 2)}\n`);
        if (valid(destination, expected)) return library;
        try {
            renameSync(staging, destination);
        } catch (problem) {
            // A Windows producer can see the destination while its winner is still publishing.
            for (let attempt = 0; attempt < winnerWaitTries; attempt++) {
                if (valid(destination, expected)) return library;
                await delay(winnerWaitMs);
            }
            throw problem;
        }
        return library;
    } finally {
        rmSync(working, { recursive: true, force: true });
    }
}

async function main() {
    const { values, positionals } = parseArgs({
        options: { cache: { type: 'string' }, help: { type: 'boolean', short: 'h' } }, allowPositionals: true,
    });
    if (values.help) {
        process.stdout.write('Usage: wgpu-native [TARGET] [--cache PATH]\n');
        return;
    }
    if (positionals.length > 1) throw new Error('expected at most one target');
    const offline = ['1', 'true', 'yes', 'on'].includes((process.env.NUPP_HOST_OFFLINE ?? '').toLowerCase());
    const target = positionals[0] ?? hostTarget();
    const path = await provision(target, values.cache ?? cacheHome(root), process.env.NUPP_HOST_SOURCE_DIR, offline);
    process.stdout.write(`${path}\n`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
    try {
        await main();
    } catch (problem) {
        process.stderr.write(`wgpu-native: ${problem.message}\n`);
        process.exitCode = 1;
    }
}
