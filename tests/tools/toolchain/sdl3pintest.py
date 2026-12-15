"""SDL3 provisioning tests use synthetic archives and never load a library."""
import concurrent.futures
import hashlib
import importlib.machinery
import importlib.util
import json
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[3]


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(ROOT / path))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


sdl3 = load("sdl3_provision_test", "scripts/sdl3")
builder = load("sdl3_linux_build_test", "scripts/sdl3-linux-build")

LIBRARY = b"synthetic library, never loaded"
HEADERS = {"include/SDL3/SDL.h": b"synthetic header", "include/SDL3/SDL_video.h": b"synthetic video header"}
NOTICE = "SDL3-LICENSE.txt"


def record_for(archive, library_member, library, root, extra=None):
    files = {library: hashlib.sha256(LIBRARY).hexdigest(), **{name: hashlib.sha256(data).hexdigest() for name, data in HEADERS.items()}}
    return {"url": "https://example.invalid/" + archive.name, "sha256": sdl3.digest(archive), "format": "zip", "root": root,
            "libraryMember": library_member, "library": library, "librarySha256": files[library],
            "headersSha256": sdl3.headers_digest(files), **(extra or {})}


class ProvisionTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        (self.root / "notices").mkdir()
        (self.root / "notices" / NOTICE).write_bytes(b"synthetic notice")
        self.source = self.root / "source"
        self.source.mkdir()
        self.cache = self.root / "cache"
        self.vc = self.write_zip("SDL3-devel-test-VC.zip", "SDL3-test/", "lib/x64/SDL3.dll")
        self.linux = self.write_zip("SDL3-test-linux.zip", "", "lib/libSDL3.so.0")
        self.pins = {"version": "test", "notices": {NOTICE: sdl3.digest(self.root / "notices" / NOTICE)}, "targets": {
            "windows": record_for(self.vc, "lib/x64/SDL3.dll", "lib/SDL3.dll", "SDL3-test/"),
            "linux": record_for(self.linux, "lib/libSDL3.so.0", "lib/libSDL3.so.0", "")}}
        self.write_pins()
        for started in (patch.object(sdl3, "ROOT", self.root),
                        patch.object(sdl3.subprocess, "run", side_effect=AssertionError("a process was started"))):
            started.start()
            self.addCleanup(started.stop)

    def write_zip(self, name, root, library_member):
        path = self.source / name
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr(root + library_member, LIBRARY)
            for member, data in HEADERS.items():
                archive.writestr(root + member, data)
            archive.writestr(root + "include/SDL3/readme.txt", b"not a header")
            archive.writestr("../../outside", b"must not extract")
        return path

    def write_pins(self):
        (self.root / "scripts").mkdir(exist_ok=True)
        (self.root / "scripts/sdl3.pins.json").write_text(json.dumps(self.pins))

    def provision(self, target="windows"):
        return sdl3.provision(target, self.cache, self.source, True)

    def test_verified_cold_and_offline_warm_use_no_network_or_process(self):
        with patch.object(sdl3.urllib.request, "urlopen", side_effect=AssertionError("network")):
            first = self.provision()
            self.assertEqual(first.read_bytes(), LIBRARY)
            self.assertEqual(first.name, "SDL3.dll")
            self.assertEqual((first.parents[1] / "include/SDL3/SDL.h").read_bytes(), HEADERS["include/SDL3/SDL.h"])
            self.assertFalse((first.parents[1] / "include/SDL3/readme.txt").exists())
            self.assertEqual((first.parents[1] / "notices" / NOTICE).read_bytes(), b"synthetic notice")
            self.vc.unlink()
            self.assertEqual(self.provision(), first)
        self.assertFalse((self.root / "outside").exists())

    def test_linux_archive_with_another_digest_is_refused(self):
        self.linux.write_bytes(b"another build")
        with self.assertRaisesRegex(ValueError, "refusing archive"):
            self.provision("linux")
        self.assertFalse(any(self.cache.rglob("libSDL3.so.0")))

    def test_linux_archive_installs_where_the_pin_says(self):
        library = self.provision("linux")
        self.assertEqual(library, next(self.cache.rglob("libSDL3.so.0")))
        self.assertEqual(library.read_bytes(), LIBRARY)

    def test_mutated_file_and_forged_receipt_are_refused(self):
        first = self.provision()
        first.write_bytes(b"mutated")
        receipt = first.parents[1] / "receipt.json"
        data = json.loads(receipt.read_text())
        data["files"]["lib/SDL3.dll"] = sdl3.digest(first)
        receipt.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, "corrupt"):
            self.provision()

    def test_changed_library_or_header_pin_is_refused(self):
        self.pins["targets"]["windows"]["librarySha256"] = "0" * 64
        self.write_pins()
        with self.assertRaisesRegex(ValueError, "library does not match"):
            self.provision()
        self.pins["targets"]["windows"]["librarySha256"] = hashlib.sha256(LIBRARY).hexdigest()
        self.pins["targets"]["windows"]["headersSha256"] = "0" * 64
        self.write_pins()
        with self.assertRaisesRegex(ValueError, "headers do not match"):
            self.provision()

    def test_changed_notice_is_refused(self):
        (self.root / "notices" / NOTICE).write_bytes(b"altered")
        with self.assertRaisesRegex(ValueError, "notice drift"):
            self.provision()

    def test_unknown_target_and_missing_offline_archive_fail(self):
        with self.assertRaisesRegex(ValueError, "no pinned binary"):
            sdl3.provision("absent", self.cache, self.source, True)
        self.vc.unlink()
        with self.assertRaisesRegex(ValueError, "offline"):
            self.provision()

    def test_concurrent_producers_publish_one_complete_directory(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
            paths = list(pool.map(lambda _: self.provision(), range(3)))
        self.assertEqual(len(set(paths)), 1)
        self.assertTrue(sdl3.valid(paths[0].parents[1], self.pins["targets"]["windows"]))

    def test_disk_image_installs_the_macos_framework(self):
        record = {"format": "dmg", "frameworkGlob": "*.xcframework/macos-*/SDL3.framework", "libraryMember": "Versions/A/SDL3",
                  "library": "lib/libSDL3.dylib"}

        def fake(command, **options):
            if command[0] == "hdiutil" and command[1] == "attach":
                framework = Path(command[command.index("-mountpoint") + 1]) / "SDL3.xcframework/macos-arm64_x86_64/SDL3.framework"
                (framework / "Versions/A").mkdir(parents=True)
                (framework / "Versions/A/SDL3").write_bytes(LIBRARY)
                (framework / "Headers").mkdir()
                (framework / "Headers/SDL.h").write_bytes(HEADERS["include/SDL3/SDL.h"])
            return None

        with patch.object(sdl3.subprocess, "run", side_effect=fake):
            found = sdl3.from_disk_image(b"image", record)
        self.assertEqual(found, {"lib/libSDL3.dylib": LIBRARY, "include/SDL3/SDL.h": HEADERS["include/SDL3/SDL.h"]})

    def test_pinned_records_name_every_digest_and_the_notice(self):
        pins = json.loads((ROOT / "scripts/sdl3.pins.json").read_text())
        self.assertEqual(sorted(pins["targets"]), ["aarch64-apple-darwin", "aarch64-unknown-linux-gnu", "x86_64-apple-darwin",
                                                    "x86_64-pc-windows-msvc", "x86_64-unknown-linux-gnu"])
        for target in ("x86_64-unknown-linux-gnu", "aarch64-unknown-linux-gnu"):
            self.assertTrue(pins["targets"][target]["url"].startswith(
                "https://github.com/nupp-lang/nupp/releases/download/sdl3-3.4.22-linux.1/SDL3-3.4.22-" + target))
        self.assertRegex(pins["commit"], "^[0-9a-f]{40}$")
        for target, record in pins["targets"].items():
            for key in ("sha256", "librarySha256", "headersSha256"):
                self.assertRegex(record[key], "^[0-9a-f]{64}$", f"{target} {key}")
            self.assertGreater(record["librarySize"], 0)
        for name, expected in pins["notices"].items():
            self.assertEqual(sdl3.digest(ROOT / "notices" / name), expected)


class LinuxBuildTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)

    def test_source_archive_with_another_digest_is_refused(self):
        archive = self.root / "source.tar.gz"
        with tarfile.open(archive, "w:gz") as package:
            package.add(self.root, arcname="SDL3-test")
        pins = {"source": {"sha256": "0" * 64, "prefix": "SDL3-test"}}
        with self.assertRaisesRegex(ValueError, "refusing it"):
            builder.extract_source(archive, pins, self.root / "out")
        self.assertFalse((self.root / "out").exists())
        pins["source"]["sha256"] = builder.digest(archive)
        self.assertEqual(builder.extract_source(archive, pins, self.root / "out"), self.root / "out/SDL3-test")

    def test_runtime_libraries_come_from_the_library_strings(self):
        library = self.root / "libSDL3.so.0"
        library.write_bytes(b"\0libX11.so.6\0libwayland-client.so.0\0libSDL3.so.0\0libdecor-0.so.0\0not a library.so\0")
        self.assertEqual(builder.runtime_libraries(library), ["libX11.so.6", "libdecor-0.so.0", "libwayland-client.so.0"])

    def test_glibc_floor_is_the_newest_symbol_version_compared_as_numbers(self):
        listing = "0 g DF .text 0 GLIBC_2.9 a\n0 g DF .text 0 (GLIBC_2.38) b\n0 g DF .text 0 GLIBC_2.4 c\n"
        shown = type("Shown", (), {"stdout": listing})()
        with patch.object(builder.subprocess, "run", return_value=shown):
            self.assertEqual(builder.glibc_floor(self.root / "library"), "2.38")

    def test_archive_bytes_depend_only_on_the_inputs(self):
        prefix = self.root / "prefix"
        (prefix / "lib").mkdir(parents=True)
        (prefix / "include/SDL3").mkdir(parents=True)
        (prefix / "lib/libSDL3.so.0").write_bytes(LIBRARY)
        for name, data in HEADERS.items():
            (prefix / name).write_bytes(data)
        first, second = self.root / "a.zip", self.root / "b.zip"
        builder.write_archive(first, prefix, b"notice", 1796143581)
        builder.write_archive(second, prefix, b"notice", 1796143581)
        self.assertEqual(first.read_bytes(), second.read_bytes())
        with zipfile.ZipFile(first) as package:
            self.assertEqual(package.namelist(), sorted(package.namelist()))
            self.assertIn(builder.LIBRARY, package.namelist())
            self.assertIn("notices/" + NOTICE, package.namelist())
        builder.write_archive(second, prefix, b"another notice", 1796143581)
        self.assertNotEqual(first.read_bytes(), second.read_bytes())


if __name__ == "__main__":
    unittest.main()
