"""Patch an immediate integer in a v8 leaf function of the measured native binary."""

import hashlib
import os
import struct
import subprocess
import tempfile
from pathlib import Path

WORD = struct.Struct("<Q")
FUNCTION = struct.Struct("<15Q")
LOW_BITS = (1 << 48) - 1
INTEGER_TAG = 0x7FFF


class Unsupported(ValueError):
    pass


def expect(test, message):
    if not test:
        raise Unsupported(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


class Artifact:
    """Read the v8 function records and line trailers written by coreartifact.encode."""

    def __init__(self, data, *, chunk):
        if chunk:
            magic, size, relocations = struct.unpack_from("<3Q", data)
            expect(
                magic == 0x0001007070754E1B
                and len(data) == 24 + size + relocations * 8,
                "chunk header",
            )
            self.start = 24
        else:
            magic, version, target, entry, code, size, *_ = struct.unpack_from(
                "<8s8Q", data
            )
            expect(
                magic == b"NUPPCORE" and (version, target, entry, code) == (1, 4, 0, 8),
                "native bundle header",
            )
            self.start = 72 + code
            expect(self.start + size == len(data), "native bundle extent")
        self.data = data[self.start : self.start + size]
        version, length, self.count, _, self.records = struct.unpack_from(
            "<5Q", self.data
        )
        expect(version == 8 and length == size, "v8 catalog required")

    def owners(self):
        for index in range(self.count):
            yield FUNCTION.unpack_from(self.data, self.records + index * FUNCTION.size)

    def leaf(self, path, first, last):
        matches = []
        for record in self.owners():
            (
                _,
                _,
                kind,
                _,
                effect,
                code,
                count,
                values,
                pool,
                constants,
                _,
                calls,
                lines,
                _,
                lands,
            ) = record
            if kind != 1 or not lines or calls or count != 2 or constants != 1:
                continue
            start, end, source = struct.unpack_from("<3Q", self.data, lines + count * 8)
            if (start, end) != (first, last) or not source:
                continue
            offset = source & LOW_BITS
            length = WORD.unpack_from(self.data, offset)[0]
            if self.data[offset + 8 : offset + 8 + length] != ("@" + path).encode():
                continue
            word = WORD.unpack_from(self.data, pool)[0]
            if word >> 48 == INTEGER_TAG:
                instructions = self.data[code : code + 16 * count]
                line_map = self.data[lines : lines + count * 8]
                matches.append(
                    (
                        self.start + pool,
                        word,
                        (instructions, values, effect, lands, line_map),
                    )
                )
        expect(len(matches) == 1, "missing or ambiguous leaf function")
        return matches[0]


def create(base, previous_chunk, updated_chunk, source, first, last):
    previous = Artifact(previous_chunk, chunk=True).leaf(source, first, last)
    updated = Artifact(updated_chunk, chunk=True).leaf(source, first, last)
    _, base_word, base_shape = Artifact(base, chunk=False).leaf(source, first, last)
    offset, old, shape = previous
    new_offset, new, new_shape = updated
    expect(
        offset == new_offset and old != new and old == base_word,
        "base constant differs",
    )
    expect(base_shape == shape == new_shape, "leaf instructions or frame differ")
    replaced = WORD.pack(new)
    expect(
        previous_chunk[:offset] + replaced + previous_chunk[offset + 8 :]
        == updated_chunk,
        "module also changed outside the leaf's immediate constant",
    )
    return {
        "baseSha256": digest(base),
        "source": source,
        "definitionLines": [first, last],
        "old": f"{old:016x}",
        "new": f"{new:016x}",
    }


def apply(base_path, patch, destination):
    """Clone the original, verify the base and old slot, then publish the new file."""
    destination.parent.mkdir(parents=True, exist_ok=True)
    expect(
        destination.resolve() != base_path.resolve(), "base cannot be the destination"
    )
    with tempfile.TemporaryDirectory(dir=destination.parent) as temporary:
        clone = Path(temporary) / "clone"
        subprocess.run(["cp", "-c", str(base_path), str(clone)], check=True)
        base = clone.read_bytes()
        expect(digest(base) == patch["baseSha256"], "wrong base bundle")
        offset, word, _ = Artifact(base, chunk=False).leaf(
            patch["source"], *patch["definitionLines"]
        )
        expect(word == int(patch["old"], 16), "wrong old constant")
        new = int(patch["new"], 16)
        expect(new >> 48 == INTEGER_TAG, "replacement must be an immediate integer")
        with clone.open("r+b") as out:
            out.seek(offset)
            out.write(WORD.pack(new))
        os.replace(clone, destination)
