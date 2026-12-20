// Packet format conformance only. Run under Node with no browser or GPU.

import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import test from "node:test";
import { decodePacket } from "./packet.mjs";

function readFixture(name) {
    const root = new URL(`./fixtures/${name}/`, import.meta.url);
    return {
        root,
        bytes: readFileSync(new URL("frame.packet", root)),
        source: readFileSync(new URL("frame.json", root), "utf8"),
    };
}

for (const name of ["tecs-shapes", "vertex-triangle"]) {
    test(`decodes every record in ${name}`, () => {
        const { root, bytes, source } = readFixture(name);
        const { setup, frame, ...metadata } = JSON.parse(source, function (key, value) {
            // The Nupp fixture reader omits absent descriptor fields.
            if (value === null && !Array.isArray(this)) {
                return undefined;
            }
            return key === "PointerId" ? [...value, 1] : value;
        });
        // A packet can start inside a JS heap buffer.
        const storage = new Uint8Array(bytes.length + 3);
        storage.set(bytes, 3);
        const decoded = decodePacket(storage.subarray(3));
        assert.deepEqual(decoded.metadata, metadata);
        assert.deepEqual(decoded.setup, setup);
        assert.deepEqual(decoded.frame, frame);

        const names = readdirSync(root).filter(name => /\.(bin|wgsl)$/.test(name));
        assert.deepEqual([...decoded.assets.keys()].sort(), names.sort());
        for (const name of names) {
            const captured = readFileSync(new URL(name, root));
            assert.deepEqual(Buffer.from(decoded.assets.get(name)), captured, name);
        }
    });
}

test("rejects a truncated packet and names the record", () => {
    const { root, bytes, source } = readFixture("tecs-shapes");
    const { setup, frame } = JSON.parse(source);
    const assetCount = readdirSync(root).filter(name => /\.(bin|wgsl)$/.test(name)).length;
    const finalRecord = 1 + setup.length + frame.length + assetCount;
    assert.throws(() => decodePacket(bytes.subarray(0, -1)), {
        message: `graphics packet record ${finalRecord}: record exceeds the packet`
    });
});

test("rejects malformed command data and names the record", () => {
    const { bytes } = readFixture("vertex-triangle");
    bytes[24] = 0;
    assert.throws(() => decodePacket(bytes), {
        message: "graphics packet record 1: invalid command data"
    });
});

test("rejects unknown format versions and names the header", () => {
    const { bytes } = readFixture("vertex-triangle");
    bytes.writeUInt32LE(2, 8);
    assert.throws(() => decodePacket(bytes), {
        message: "graphics packet header: unsupported graphics packet version 2"
    });
});
