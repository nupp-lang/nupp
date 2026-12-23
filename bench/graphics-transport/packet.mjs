// Version 1 graphics transport decoder. The packet bytes remain owned by the caller.

const MAGIC = new TextEncoder().encode("NUPPGPU\0");
const VERSION = 1;
const METADATA = 1;
const SETUP = 2;
const FRAME = 3;
const ASSET = 4;
const MAX_PACKET_BYTES = 16 * 1024 * 1024;
const HEADER_BYTES = 16;
const RECORD_HEADER_BYTES = 8;
const text = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

function invalidRecord(index, message) {
    throw new Error(`graphics packet record ${index}: ${message}`);
}

function decodeAsset(payload, index, assets) {
    if (payload.length < 4) {
        invalidRecord(index, "asset has no name length");
    }
    const fields = new DataView(payload.buffer, payload.byteOffset, payload.byteLength);
    const nameBytes = fields.getUint32(0, true);
    if (nameBytes === 0 || nameBytes > payload.length - 4) {
        invalidRecord(index, "asset name exceeds the record");
    }
    const name = decodeText(payload.subarray(4, 4 + nameBytes), index, "invalid asset name");
    if (name.startsWith(".") || /[^A-Za-z0-9_.-]/.test(name) || assets.has(name)) {
        invalidRecord(index, "invalid or duplicate asset name");
    }
    assets.set(name, payload.subarray(4 + nameBytes));
}

function decodeText(bytes, index, failure) {
    try {
        return text.decode(bytes);
    } catch {
        invalidRecord(index, failure);
    }
}

function decodeAction(payload, index) {
    const json = decodeText(payload, index, "invalid command data");
    try {
        return JSON.parse(json);
    } catch {
        invalidRecord(index, "invalid command data");
    }
}

export function decodePacket(bytes) {
    if (bytes.length < HEADER_BYTES || bytes.length > MAX_PACKET_BYTES
        || MAGIC.some((byte, index) => byte !== bytes[index])) {
        throw new Error("invalid graphics packet header");
    }
    const fields = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const version = fields.getUint32(8, true);
    if (version !== VERSION) {
        throw new Error(`graphics packet header: unsupported graphics packet version ${version}`);
    }

    const records = fields.getUint32(12, true);
    const result = { metadata: null, setup: [], frame: [], assets: new Map() };
    let position = HEADER_BYTES;
    let previous = 0;
    for (let index = 1; index <= records; index++) {
        if (position > bytes.length - RECORD_HEADER_BYTES) {
            invalidRecord(index, "missing record header");
        }
        const kind = fields.getUint32(position, true);
        if (kind < METADATA || kind > ASSET || kind < previous || (kind === METADATA) !== (index === 1)) {
            invalidRecord(index, "unknown or out-of-order record kind");
        }
        const size = fields.getUint32(position + 4, true);
        const start = position + RECORD_HEADER_BYTES;
        const end = start + size;
        const padding = (4 - size % 4) % 4;
        if (end + padding > bytes.length) {
            invalidRecord(index, "record exceeds the packet");
        }
        if (bytes.subarray(end, end + padding).some(byte => byte !== 0)) {
            invalidRecord(index, "nonzero alignment padding");
        }

        const payload = bytes.subarray(start, end);
        switch (kind) {
        case METADATA:
            result.metadata = decodeAction(payload, index);
            break;
        case SETUP:
            result.setup.push(decodeAction(payload, index));
            break;
        case FRAME:
            result.frame.push(decodeAction(payload, index));
            break;
        case ASSET:
            decodeAsset(payload, index, result.assets);
            break;
        }
        position = end + padding;
        previous = kind;
    }
    if (position !== bytes.length || result.metadata?.schema !== VERSION || result.frame.length === 0) {
        throw new Error("incomplete graphics packet frame");
    }
    return result;
}
