// Independent stream vectors: Node's codec, not the provider under test.
// Kept apart from compression-codec.mjs so regenerating these leaves the
// block-kind corpus, which another zlib would encode differently, untouched.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const directory = process.argv[2];
if (!directory) throw new Error('vector output directory required');
fs.mkdirSync(directory, {recursive: true});
const input = fs.readFileSync(new URL('./compression-codec/input.bin', import.meta.url));
const zeros = Buffer.alloc(1 << 20);
const limits = Buffer.concat([input, Buffer.alloc((1 << 16) - input.length)]);
const formats = [
  ['gzip', zlib.gzipSync, zlib.createGzip],
  ['zlib', zlib.deflateSync, zlib.createDeflate],
  ['deflate-raw', zlib.deflateRawSync, zlib.createDeflateRaw],
];

// A stream flushed mid-way, as a writer that flushes leaves it: a sync flush
// after 1000 input bytes and a full flush after 3000.
function flushed(create) {
  return new Promise((resolve, reject) => {
    const stream = create({level: 6});
    const parts = [];
    stream.on('data', (part) => parts.push(part));
    stream.on('error', reject);
    stream.on('end', () => resolve(Buffer.concat(parts)));
    stream.write(input.subarray(0, 1000));
    stream.flush(zlib.constants.Z_SYNC_FLUSH, () => {
      stream.write(input.subarray(1000, 3000));
      stream.flush(zlib.constants.Z_FULL_FLUSH, () => stream.end(input.subarray(3000)));
    });
  });
}

function write(name, bytes) {
  fs.writeFileSync(path.join(directory, name), bytes);
}

for (const [name, compress, create] of formats) {
  write(`${name}-empty.bin`, compress(Buffer.alloc(0)));
  write(`${name}-zeros.bin`, compress(zeros, {level: 9}));
  write(`${name}-limits.bin`, compress(limits, {level: 9}));
  write(`${name}-flushed.bin`, await flushed(create));
}

// Three gzip members, the middle one empty, decode to input.bin.
write('gzip-members.bin', Buffer.concat([
  zlib.gzipSync(input.subarray(0, 1500)),
  zlib.gzipSync(Buffer.alloc(0)),
  zlib.gzipSync(input.subarray(1500)),
]));

// A gzip member carrying every optional header field (RFC 1952 2.3.1):
// FEXTRA, FNAME, FCOMMENT and FHCRC, around Node's raw DEFLATE body.
const extra = Buffer.from('Nx\x04\x00test', 'latin1');
const fixed = Buffer.from([0x1f, 0x8b, 8, 0x1e, 0, 0, 0, 0, 0, 3]);
const header = Buffer.concat([
  fixed,
  Buffer.from([extra.length & 255, extra.length >> 8]),
  extra,
  Buffer.from('input.bin\0', 'latin1'),
  Buffer.from('independent vector\0', 'latin1'),
]);
const headerCrc = zlib.crc32(header) & 0xffff;
const trailer = Buffer.alloc(8);
trailer.writeUInt32LE(zlib.crc32(input), 0);
trailer.writeUInt32LE(input.length, 4);
write('gzip-header-fields.bin', Buffer.concat([
  header,
  Buffer.from([headerCrc & 255, headerCrc >> 8]),
  zlib.deflateRawSync(input, {level: 6}),
  trailer,
]));
