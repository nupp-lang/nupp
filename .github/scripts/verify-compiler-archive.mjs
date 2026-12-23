// Inspect the regular USTAR and GNU TAR members produced by the compiler jobs.
import { createHash } from 'node:crypto';
import { closeSync, fstatSync, openSync, readFileSync, readSync } from 'node:fs';
import { join } from 'node:path';

export const MAX_TAR_BYTES = 256 * 1024 * 1024;
const BLOCK_BYTES = 512;
const MAX_MEMBERS = 1024;
const MAX_LONG_NAME_BYTES = 4096;
const GENERATION = /^[0-9a-f]{64}$/;

export class HandoffUnavailable extends Error {}

function readAt(fd, byteOffset, bytes) {
    const buffer = Buffer.allocUnsafe(bytes);
    let read = 0;
    while (read < bytes) {
        const next = readSync(fd, buffer, read, bytes - read, byteOffset + read);
        if (next === 0) throw new HandoffUnavailable('truncated compiler archive');
        read += next;
    }
    return buffer;
}

function text(buffer, start = 0, end = buffer.length) {
    const field = buffer.subarray(start, end);
    const terminator = field.indexOf(0);
    const content = field.subarray(0, terminator < 0 ? undefined : terminator);
    if (content.some(byte => byte < 32 || byte > 126)) {
        throw new HandoffUnavailable('unexpected compiler archive member');
    }
    return content.toString('ascii');
}

function octal(buffer, start, end) {
    const field = /^ *([0-7]+)[\x00 ]*$/.exec(buffer.subarray(start, end).toString('latin1'));
    if (!field) throw new HandoffUnavailable('invalid compiler archive header');
    return Number.parseInt(field[1], 8);
}

function headerInfo(header) {
    const magic = header.subarray(257, 265).toString('latin1');
    const ustar = magic === 'ustar\x0000';
    if (!ustar && magic !== 'ustar  \x00') throw new HandoffUnavailable('unknown compiler archive format');
    const expected = octal(header, 148, 156);
    let sum = 8 * 32;
    for (const byte of header.subarray(0, 148)) sum += byte;
    for (const byte of header.subarray(156)) sum += byte;
    if (sum !== expected) throw new HandoffUnavailable('invalid compiler archive header');
    const prefix = ustar ? text(header, 345, 500) : '';
    const filename = text(header, 0, 100);
    return {
        name: prefix ? `${prefix}/${filename}` : filename,
        type: String.fromCharCode(header[156]),
        link: text(header, 157, 257),
        size: octal(header, 124, 136),
    };
}

function validPath(name) {
    const segments = name.split('/');
    return segments[0] === 'core-cli' && segments.every(segment =>
        segment !== '.' && segment !== '..' && /^[A-Za-z0-9_ .+@-]+$/.test(segment) && !/[ .]$/.test(segment));
}

function membersOf(fd, seed = false) {
    const length = fstatSync(fd).size;
    if (length <= 0 || length > MAX_TAR_BYTES || length % BLOCK_BYTES !== 0) {
        throw new HandoffUnavailable('compiler TAR is empty or exceeds its size limit');
    }
    const names = new Set();
    const members = new Map();
    let longName;
    let offset = 0;
    while (offset + BLOCK_BYTES <= length) {
        const header = readAt(fd, offset, BLOCK_BYTES);
        offset += BLOCK_BYTES;
        if (header.every(byte => byte === 0)) {
            if (longName || offset === length || !readAt(fd, offset, BLOCK_BYTES).every(byte => byte === 0)) {
                throw new HandoffUnavailable('invalid end of compiler archive');
            }
            return members;
        }
        const entry = { ...headerInfo(header), offset };
        offset += Math.ceil(entry.size / BLOCK_BYTES) * BLOCK_BYTES;
        if (entry.size > MAX_TAR_BYTES || offset > length) throw new HandoffUnavailable('truncated compiler archive');
        if (entry.type === 'L' && !longName && entry.size > 0 && entry.size <= MAX_LONG_NAME_BYTES) {
            longName = text(readAt(fd, entry.offset, entry.size));
            if (!longName) throw new HandoffUnavailable('empty compiler archive member name');
            continue;
        }
        const rawName = longName ?? entry.name;
        longName = undefined;
        // The seed job archives ".". Normalize its paths for inspection
        // only. Its private builder is never unpacked or installed.
        const path = seed ? rawName.replace(/^\.\//, '') : rawName;
        const relative = entry.type === '5' ? path.replace(/\/$/, '') : path;
        if (seed && entry.type === '5' && (relative === '' || relative === '.')) continue;
        const name = seed ? `core-cli/${relative}` : relative;
        const folded = name.toLowerCase();
        if (!validPath(name) || names.has(folded) || members.size >= MAX_MEMBERS) {
            throw new HandoffUnavailable('unexpected compiler archive member');
        }
        if (entry.type === '2') {
            if (entry.size !== 0 || entry.link === '.' || entry.link === '..' || !/^[A-Za-z0-9_.+-]+$/.test(entry.link)) {
                throw new HandoffUnavailable('compiler archive link leaves its directory');
            }
        } else if (entry.type !== '0' && entry.type !== '\x00' && (entry.type !== '5' || entry.size !== 0)) {
            throw new HandoffUnavailable('unexpected compiler archive entry type');
        }
        names.add(folded);
        members.set(name, entry);
    }
    throw new HandoffUnavailable('truncated compiler archive');
}

function regular(table, name, limit = MAX_TAR_BYTES) {
    const entry = table.get(`core-cli/${name}`);
    if (!entry || (entry.type !== '0' && entry.type !== '\x00') || entry.size <= 0 || entry.size > limit) {
        throw new HandoffUnavailable('missing or oversized compiler archive record');
    }
    return entry;
}

function pairDigest(fd, table, prefix, suffix) {
    const digest = createHash('sha256');
    for (const file of [`runtime${suffix}`, 'compiler.bundle']) {
        const { offset, size } = regular(table, prefix + file);
        const chunk = 1024 * 1024;
        for (let at = 0; at < size; at += chunk) digest.update(readAt(fd, offset + at, Math.min(chunk, size - at)));
    }
    return digest.digest('hex');
}

function windowsProducer(stage) {
    const fd = openSync(stage, 'r');
    try {
        return pairDigest(fd, membersOf(fd, true), '', '.exe');
    } finally {
        closeSync(fd);
    }
}

// A PR built once can have a builder from older sources. The queue
// restores its own ancestor before downloading the PR archive. Compare
// both the builder records and the bytes with that independent copy.
function matchAncestor(cache, record, anchor, producer) {
    for (const name of ['builder', `${anchor}/format`, `${anchor}/source`, `${anchor}/lowering`]) {
        if (readFileSync(join(cache, name), 'utf8').trim() !== record(name)) {
            throw new HandoffUnavailable('compiler builder differs from the restored ancestor');
        }
    }
    const digest = createHash('sha256');
    for (const name of ['runtime', 'compiler.bundle']) digest.update(readFileSync(join(cache, anchor, name)));
    if (digest.digest('hex') !== producer) {
        throw new HandoffUnavailable('compiler builder bytes differ from the restored ancestor');
    }
}

export function requireCompilerProducer(path, suffix, windowsStage, ancestor) {
    const fd = openSync(path, 'r');
    try {
        const table = membersOf(fd);
        function record(name) {
            const entry = regular(table, name, 256);
            const bytes = readAt(fd, entry.offset, entry.size);
            if (bytes.some(byte => byte > 127 || byte === 0)) throw new HandoffUnavailable('invalid compiler archive record');
            return bytes.toString('ascii').trim();
        }

        const selected = record('current');
        if (!GENERATION.test(selected) || record(`${selected}/format`) !== 'nupp-core-cli-1') {
            throw new HandoffUnavailable('unknown compiler generation format');
        }
        regular(table, `${selected}/runtime${suffix}`);
        regular(table, `${selected}/compiler.bundle`);
        let producer;
        if (windowsStage) {
            // build-from records the producer digest without installing
            // the private seed. Its own receipt binds it to these inputs.
            if (suffix !== '.exe' || !GENERATION.test(record(`${selected}/source`))
                || !GENERATION.test(record(`${selected}/lowering`))) {
                throw new HandoffUnavailable('invalid Windows compiler records');
            }
            producer = windowsProducer(windowsStage);
        } else {
            const builder = record('builder').split(/\s+/);
            const [pin, anchor] = builder;
            if (builder.length !== 2 || !GENERATION.test(pin) || !GENERATION.test(anchor) || selected === anchor) {
                throw new HandoffUnavailable('missing distinct compiler builder');
            }
            let sameSources = true;
            for (const identity of ['source', 'lowering']) {
                const value = record(`${selected}/${identity}`);
                const previous = record(`${anchor}/${identity}`);
                if (!GENERATION.test(value) || !GENERATION.test(previous)) {
                    throw new HandoffUnavailable('invalid compiler source or lowering record');
                }
                if (value !== previous) sameSources = false;
            }
            if (record(`${anchor}/format`) !== 'nupp-core-cli-1') {
                throw new HandoffUnavailable('unknown compiler generation format');
            }
            producer = pairDigest(fd, table, `${anchor}/`, suffix);
            if (!sameSources) {
                if (!ancestor || suffix) throw new HandoffUnavailable('compiler builder came from different sources');
                matchAncestor(ancestor, record, anchor, producer);
            }
        }
        if (record(`${selected}/builder`) !== `core ${producer}`) {
            throw new HandoffUnavailable('compiler builder digest differs from its recorded producer');
        }
    } finally {
        closeSync(fd);
    }
}
