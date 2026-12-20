// Inspect the regular USTAR and GNU TAR members produced by the compiler jobs.
import { createHash } from 'node:crypto';
import { closeSync, fstatSync, openSync, readSync } from 'node:fs';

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

function membersOf(fd) {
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
        const name = entry.type === '5' ? rawName.replace(/\/$/, '') : rawName;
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

export function requireSelfHosted(path, suffix) {
    const fd = openSync(path, 'r');
    try {
        const table = membersOf(fd);
        function member(name, limit = MAX_TAR_BYTES) {
            const entry = table.get(`core-cli/${name}`);
            if (!entry || (entry.type !== '0' && entry.type !== '\x00') || entry.size <= 0 || entry.size > limit) {
                throw new HandoffUnavailable('missing or oversized compiler archive record');
            }
            return entry;
        }

        function record(name) {
            const entry = member(name, 256);
            const bytes = readAt(fd, entry.offset, entry.size);
            if (bytes.some(byte => byte > 127 || byte === 0)) throw new HandoffUnavailable('invalid compiler archive record');
            return bytes.toString('ascii').trim();
        }

        const selected = record('current');
        const builder = record('builder').split(/\s+/);
        const [pin, anchor] = builder;
        if (builder.length !== 2 || ![selected, pin, anchor].every(value => GENERATION.test(value)) || selected === anchor) {
            throw new HandoffUnavailable('missing distinct compiler builder');
        }
        for (const identity of ['source', 'lowering']) {
            const value = record(`${selected}/${identity}`);
            if (!GENERATION.test(value) || value !== record(`${anchor}/${identity}`)) {
                throw new HandoffUnavailable('compiler builder came from different sources');
            }
        }
        if ([selected, anchor].some(key => record(`${key}/format`) !== 'nupp-core-cli-1')) {
            throw new HandoffUnavailable('unknown compiler generation format');
        }
        const digest = createHash('sha256');
        for (const binary of [`runtime${suffix}`, 'compiler.bundle']) {
            const { offset, size } = member(`${anchor}/${binary}`);
            const chunk = 1024 * 1024;
            for (let at = 0; at < size; at += chunk) digest.update(readAt(fd, offset + at, Math.min(chunk, size - at)));
            member(`${selected}/${binary}`);
        }
        if (record(`${selected}/builder`) !== `core ${digest.digest('hex')}`) {
            throw new HandoffUnavailable('compiler builder digest differs from its current-source builder');
        }
    } finally {
        closeSync(fd);
    }
}
