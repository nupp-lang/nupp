"""Bootstrap delivery refuses untrusted inputs and never executes the bridge."""
import argparse
import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
import subprocess
import sys
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


seed = load("bootstrap_seed", ROOT / "scripts/bootstrap-seed")
cli = load("vm_cli", ROOT / "scripts/vm-cli")


class Delivery(unittest.TestCase):
    def setUp(self):
        # Each case supplies its own file URL and any offline settings.
        host = patch.dict(os.environ, {"NUPP_HOST_OFFLINE": "", "NUPP_HOST_SOURCE_DIR": ""})
        host.start()
        self.addCleanup(host.stop)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.package = self.root / "input"
        self.package.mkdir()
        (self.package / "runtime").write_bytes(b"runtime fixture")
        (self.package / "runtime").chmod(0o755)
        (self.package / "compiler.image").write_bytes(b"nupp.tools.vm.root fixture")
        self.archive = self.root / "seed.tar.gz"
        args = argparse.Namespace(runtime=self.package / "runtime", image=self.package / "compiler.image",
                                  output=self.archive, source_revision="fixture")
        with patch.object(seed, "execute"), contextlib.redirect_stdout(io.StringIO()):
            seed.pack(args)
        self.pin = {"sha256": seed.digest(self.archive), "url": self.archive.as_uri(),
                    "runtimeSha256": seed.digest(self.package / "runtime"),
                    "imageSha256": seed.digest(self.package / "compiler.image")}
        self.manifest = self.root / "pins.json"
        self.manifest.write_text(json.dumps({"format": seed.FORMAT, "hosts": {seed.host(): self.pin}}))
        self.args = argparse.Namespace(manifest=self.manifest, cache=self.root / "cache")

    def fetch(self):
        with contextlib.redirect_stdout(io.StringIO()):
            seed.fetch(self.args)
        return self.args.cache / "stage0-seed" / self.pin["sha256"]

    def test_cold_fetch_executes_then_warm_reuse_verifies_without_download(self):
        with patch.object(seed, "execute") as execute:
            package = self.fetch()
            execute.assert_called_once()
        self.archive.unlink()
        with patch.object(seed, "execute") as execute, patch.object(seed.urllib.request, "urlopen") as download:
            self.assertEqual(package, self.fetch())
            execute.assert_not_called()
            download.assert_not_called()

    def test_changed_cached_runtime_or_image_is_refused(self):
        with patch.object(seed, "execute"):
            package = self.fetch()
        for name in ("runtime", "compiler.image"):
            original = (package / name).read_bytes()
            (package / name).write_bytes(b"corrupt")
            with self.assertRaisesRegex(ValueError, "pinned manifest"):
                self.fetch()
            (package / name).write_bytes(original)

    def test_corrupt_archive_is_not_unpacked_or_executed(self):
        self.archive.write_bytes(b"untrusted archive")
        with patch.object(seed, "execute") as execute, self.assertRaisesRegex(ValueError, "refusing to unpack"):
            self.fetch()
        execute.assert_not_called()

    def test_mismatched_pair_is_refused_before_execution(self):
        self.pin["imageSha256"] = "0" * 64
        self.manifest.write_text(json.dumps({"format": seed.FORMAT, "hosts": {seed.host(): self.pin}}))
        with patch.object(seed, "execute") as execute, self.assertRaisesRegex(ValueError, "compiler.image"):
            self.fetch()
        execute.assert_not_called()

    def test_absent_host_and_offline_absent_archive_fail_without_execution(self):
        with patch.object(seed, "host", return_value="unavailable-host"), self.assertRaisesRegex(ValueError, "no immutable"):
            self.fetch()
        with patch.dict(os.environ, {"NUPP_HOST_OFFLINE": "1", "NUPP_HOST_SOURCE_DIR": ""}), self.assertRaisesRegex(ValueError, "not cached"):
            self.fetch()

    def test_archive_links_and_extra_entries_are_refused(self):
        with tarfile.open(self.archive, "w:gz") as archive:
            member = tarfile.TarInfo("runtime")
            member.type, member.linkname = tarfile.SYMTYPE, "/outside"
            archive.addfile(member)
        self.pin["sha256"] = seed.digest(self.archive)
        self.manifest.write_text(json.dumps({"format": seed.FORMAT, "hosts": {seed.host(): self.pin}}))
        with self.assertRaisesRegex(ValueError, "regular files"):
            self.fetch()

    def test_execution_environment_removes_rust_and_aot_escape_hatches(self):
        with patch.dict(os.environ, {"NO_THREADED": "1", "NUPP_AOT_OBJECT": "object", "JIT_ONLY": "1"}):
            env = seed.execution_environment(self.package)
        self.assertNotIn("NO_THREADED", env)
        self.assertNotIn("NUPP_AOT_OBJECT", env)
        self.assertNotIn("JIT_ONLY", env)
        self.assertEqual((env["NO_AOT"], env["NO_JIT"], env["SIMD_INTERPRET"]), ("1", "1", "1"))


def emitted(command):
    """Where an emit command writes: its `--output`, or the output the
    bootstrap script's `emit ROOT OUTPUT` names on a seed emit."""
    if "--output" in command:
        return Path(command[command.index("--output") + 1])
    return Path(command[command.index("emit") + 2])


class Routing(unittest.TestCase):
    def test_no_cache_cannot_replay_an_inherited_emitter_cache(self):
        with patch.dict(os.environ, {"NUPP_VM_EMIT_CACHE": "older-compiler-cache"}):
            self.assertEqual(cli.compiler_environment(None)["NUPP_VM_EMIT_CACHE"], "")

    def test_lowering_caches_are_keyed_by_the_executing_runtime(self):
        # One cache directory serves every generation; what an emit kept is
        # replayed only for the same interpreter, which the emit is told.
        with tempfile.TemporaryDirectory() as temp:
            package = Path(temp)
            env = {"NUPP_VM_EMIT_CACHE": str(package / "cache"), "NO_AOT": "1"}
            (package / "runtime").write_bytes(b"old interpreter")
            old = cli.emission_environment(cli.runtime_identity(package), env)
            (package / "runtime").write_bytes(b"new interpreter")
            new = cli.emission_environment(cli.runtime_identity(package), env)
            self.assertNotEqual(old[cli.RUNTIME_IDENTITY_VARIABLE], new[cli.RUNTIME_IDENTITY_VARIABLE])
            self.assertEqual(old["NUPP_VM_EMIT_CACHE"], new["NUPP_VM_EMIT_CACHE"])
            self.assertNotIn(cli.RUNTIME_IDENTITY_VARIABLE, env)
            self.assertEqual(new["NO_AOT"], "1")
            (package / cli.RUNTIME_IDENTITY_FILE).write_text("recorded identity\n")
            self.assertEqual(cli.runtime_identity(package), "recorded identity")

    def test_old_installed_checker_falls_back_to_verified_seed_without_rust_execution(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            packages = root / "packages"
            packages.mkdir()
            (packages / "current").write_text("old")
            for name in ("old", "seed"):
                (root / name).mkdir()
                (root / name / "runtime").write_bytes(name.encode())
            calls = []
            def step(command, env=None, what=""):
                calls.append((command, env))
                if len(calls) == 1:
                    raise ValueError("unknown type float32")
                emitted(command).write_bytes(b"alias-aware lowering")
            with patch.object(cli, "PACKAGES", packages), patch.object(cli, "selected", return_value=root / "old"), \
                    patch.object(cli, "execution_seed", return_value=root / "seed"), \
                    patch.object(cli, "run_step", side_effect=step), patch.object(cli, "cargo") as cargo:
                cli.lowering_image(root / "out", root / "target", None)
                cargo.assert_not_called()
            self.assertEqual(calls[0][0][0], str(root / "old/runtime"))
            self.assertEqual(calls[1][0][0], str(root / "seed/runtime"))
            self.assertEqual(calls[1][1]["NO_AOT"], "1")

    def test_windows_bootstrap_spawns_the_toolchain_shell_explicitly(self):
        with patch.object(cli.os, "name", "nt"):
            self.assertEqual(cli.toolchain_command("stage0-seed"), ["sh.exe", str(cli.ROOT / "scripts/toolchain"), "stage0-seed"])

    def test_cold_and_warm_builds_keep_execution_off_the_source_built_bridge(self):
        for cold in (False, True):
            with self.subTest(cold=cold), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                packages = root / "packages"
                packages.mkdir()
                (packages / "current").write_text("installed")
                out = root / "out"
                out.mkdir()
                image = out / "compiler.image"
                built = root / "built-runtime"
                built.write_bytes(b"current native runtime")
                (root / "seed").mkdir()
                (root / "seed/runtime").write_bytes(b"seed runtime")
                commands = []
                def step(command, env=None, what=""):
                    commands.append((command, env))
                    emitted(command).write_bytes(b"emitted image")
                def emit(package, image, env):
                    self.assertEqual(package, root / "installed-aot")
                    image.write_bytes(b"warm image")
                args = argparse.Namespace(no_cache=True, seed="image" if cold else "vm", no_aot=True)
                with patch.object(cli, "ROOT", root), patch.object(cli, "PACKAGES", packages), \
                        patch.object(cli, "execution_seed", return_value=root / "seed"), \
                        patch.object(cli, "selected", return_value=root / "installed-aot"), \
                        patch.object(cli, "emit_with", side_effect=emit) as warm, \
                        patch.object(cli, "root_extras", return_value=""), \
                        patch.object(cli, "run_step", side_effect=step), \
                        patch.object(cli, "native_runtime_object", return_value=root / "core.o") as core, \
                        patch.object(cli, "cargo", return_value=built) as cargo, patch.object(cli, "install"):
                    cli.build_from(args, out, root / "target", image)
                    self.assertEqual(warm.call_count, 0 if cold else 1)
                    self.assertEqual(core.call_args.args[:2], (root / "seed/runtime", image))
                    self.assertEqual(cargo.call_args.args[0], "native-runtime")
                self.assertEqual(len(commands), 2 if cold else 0)
                for command, env in commands:
                    self.assertEqual(command[0], str(root / "seed/runtime"))
                    self.assertEqual(env["NO_AOT"], "1")

    def test_native_object_execution_uses_runner_while_bridge_only_measures_and_compiles(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            commands = []
            def step(command, env=None, what=""):
                commands.append((command, env))
                if "compileRuntime" in command:
                    Path(command[-1]).write_text("fixture CLIF")
            with patch.object(cli, "ROOT", root), patch.object(cli, "run_step", side_effect=step):
                cli.native_runtime_object(root / "seed-runtime", root / "new.image", root / "out", root / "target", root / "bridge")
            self.assertEqual([Path(c[0][0]).name for c in commands], ["bridge", "seed-runtime", "bridge"])
            self.assertEqual([c[0][1] for c in commands], ["native", "run", "native"])
            self.assertEqual(commands[1][1]["NO_AOT"], "1")
            self.assertNotIn("NO_THREADED", commands[1][1])

    def test_aot_image_loader_is_linked_only_after_the_nupp_object_core(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            out = root / "out"
            out.mkdir()
            built = root / "cargo-runtime"
            built.write_bytes(b"machine tool")
            core = root / "core.o"
            core.write_bytes(b"Nupp object policy")
            calls = []
            def cargo(features, target, env=None, **options):
                calls.append(("cargo", features, env))
                return built
            def native(runner, image, destination, target, tool):
                calls.append(("core", tool.read_bytes()))
                return core
            def step(command, env=None, what=""):
                calls.append(("aot", command))
                self.assertEqual(command[0], str(out / "aot-tool"))
            with patch.object(cli, "ROOT", root), patch.object(cli, "cargo", side_effect=cargo), \
                    patch.object(cli, "execution_seed", return_value=root / "seed"), \
                    patch.object(cli, "native_runtime_object", side_effect=native), \
                    patch.object(cli, "run_step", side_effect=step):
                cli.linked_runtime(root / "compiler.image", out, root / "target")
            self.assertEqual([call[0] for call in calls], ["cargo", "core", "cargo", "aot", "cargo"])
            self.assertEqual(calls[0][1], "aot")
            self.assertEqual(calls[1][1], b"machine tool")
            self.assertEqual(calls[2][1:], ("aot,native-runtime", {"NUPP_NATIVE_RUNTIME_OBJECT": str(core)}))
            self.assertEqual(calls[4][2]["NUPP_NATIVE_RUNTIME_OBJECT"], str(core))

    def test_cold_lowering_image_uses_seed_not_cargo_execution(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "seed").mkdir()
            (root / "seed/runtime").write_bytes(b"seed runtime")
            def step(command, *args):
                self.assertEqual(command[:3], [str(root / "seed/runtime"), "exec", str(root / "seed/compiler.image")])
                emitted(command).write_bytes(b"new image")
            with patch.object(cli, "PACKAGES", root / "absent"), patch.object(cli, "execution_seed", return_value=root / "seed"), \
                    patch.object(cli, "run_step", side_effect=step), patch.object(cli, "cargo") as cargo:
                cli.lowering_image(root / "out", root / "target", None)
                cargo.assert_not_called()


if __name__ == "__main__":
    unittest.main()
