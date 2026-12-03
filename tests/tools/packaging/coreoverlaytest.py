"""Cache protocol checks that do not need a built native compiler."""

import json
import runpy
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path

overlay = runpy.run_path(
    str(Path(__file__).resolve().parents[3] / "scripts/core-overlay")
)


class OverlayTest(unittest.TestCase):
    def test_relocating_and_removing_multiple_modules(self):
        # One v8 function with one string constant in its pool.
        base = bytearray(80 + 360)
        base[:8] = b"NUPPCORE"
        struct.pack_into("<5Q", base, 8, 1, 4, 0, 8, 360)
        struct.pack_into("<5Q", base, 80, 8, 360, 1, 0, 152)
        struct.pack_into("<2Q", base, 80 + 152 + 64, 280, 1)
        pointer = overlay["STRING"] | 288
        at = 80 + 280
        struct.pack_into("<Q", base, at, pointer)
        marker = overlay["MARKER"]
        struct.pack_into("<Q", base, 80 + 288, len(marker))
        base[80 + 296 : 80 + 296 + len(marker)] = marker
        self.assertEqual(overlay["slot"](base), (at, pointer))
        chunks = {"unused": b"a\0b", "nosuspend": b"\xff\n"}
        packed = overlay["pack"](base, at, chunks)
        info = {
            "base": overlay["digest"](base),
            "packed": {
                "length": len(base),
                "slot": at,
                "old": pointer,
                "bundle": overlay["digest"](packed),
            },
        }
        recovered, slot, _, held = overlay["base_and_chunks"](packed, info)
        self.assertEqual(held, chunks)
        self.assertEqual(overlay["pack"](recovered, slot, {}), base)
        self.assertEqual(overlay["pack"](recovered, slot, held), packed)
        packed[-1] ^= 1
        with self.assertRaisesRegex(ValueError, "incomplete prior generation"):
            overlay["base_and_chunks"](packed, info)

    def test_portable_inputs_and_invalidations(self):
        with tempfile.TemporaryDirectory() as folder:

            def checkout(name):
                root = Path(folder) / name
                subprocess.run(["git", "init", "-q", root], check=True)
                directory = root / "src/nupp/compiler/check"
                directory.mkdir(parents=True)
                (directory / "unused.nupp").write_text(
                    "export function install(c: state.Checker): nil\nend\n"
                )
                (root / "nupp.lua").write_text("return {}\n")
                return root

            first, second = checkout("producer"), checkout("consumer")
            paths = ["src", "nupp.lua"]
            initial = overlay["snapshot"](first, paths)
            self.assertEqual(initial, overlay["snapshot"](second, paths))
            module = second / "src/nupp/compiler/check/unused.nupp"
            module.write_text(module.read_text().replace("\nend", "\n    return\nend"))
            changed = overlay["snapshot"](second, paths)
            self.assertEqual(initial["stable"], changed["stable"])
            self.assertNotEqual(initial["factories"], changed["factories"])
            (second / "src/new.nupp").touch()
            self.assertNotEqual(
                initial["stable"], overlay["snapshot"](second, paths)["stable"]
            )
            module.unlink()
            self.assertNotIn("unused", overlay["snapshot"](second, paths)["factories"])
            manifest = second / overlay["META"]
            overlay["write_manifest"](manifest, initial)
            data = json.loads(manifest.read_text())
            data["stable"] = "damaged"
            manifest.write_text(json.dumps(data))
            with self.assertRaisesRegex(ValueError, "invalid input manifest"):
                overlay["replace"](first, second, second, paths)


if __name__ == "__main__":
    unittest.main()
