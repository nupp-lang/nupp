"""Exercise the local validator's Git and exit status contract without a host."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPTS = Path(__file__).resolve().parent
VALIDATE = SCRIPTS.parents[1] / "scripts/validate-local"


class Shards(unittest.TestCase):
    def test_grouped_shards_change_only_discovery(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "bin").mkdir()
            (root / "tests").mkdir()
            shutil.copy(SCRIPTS.parents[1] / "tests/deal.lua", root / "tests")
            runner = root / "bin/nupp"
            runner.write_text(r"""#!/bin/bash
set -eu
if [[ $1 == run ]]; then
    echo deal >> deals
    shift
    if [[ -n ${INVALID_DEAL:-} ]]; then
        cat >/dev/null
        printf '%s\n' "$INVALID_DEAL"
        exit 0
    fi
    exec luajit "$@"
fi
case "$*" in
    *--list-cases) echo discovery >> count; printf 'one/a\none/b\ntwo/c\n' ;;
    *--list-suites) echo discovery >> count; printf 'one\ntwo\nthree\n' ;;
    *) echo "$*" >> calls; test "${FAIL:-}" != yes ;;
esac
""")
            runner.chmod(0o755)

            def run(shards, selection, fail="no", invalid=""):
                (root / "count").write_text("")
                (root / "deals").write_text("")
                (root / "calls").write_text("")
                for shard in shards:
                    subprocess.run(
                        ["bash", SCRIPTS / "run-suite-shard.sh", shard, "4", "1", "1", selection],
                        cwd=root, env=dict(os.environ, TIMINGS="absent", FAIL=fail, INVALID_DEAL=invalid),
                        check=True, capture_output=True,
                    )
                self.assertEqual(len((root / "count").read_text().splitlines()), len(shards))
                self.assertEqual(len((root / "deals").read_text().splitlines()), len(shards))
                return (root / "calls").read_text().splitlines()

            for selection in ("--case-shards=one,two", "--group=native-runtime"):
                separate = run("1234", selection)
                self.assertEqual(len(separate), 3)
                self.assertEqual(run(["all"], selection), separate)
                with self.assertRaises(subprocess.CalledProcessError):
                    run(["all"], selection, fail="yes")

            for invalid in ("1 one\n2 two", "1 one\n2 two\n5 three", "1 one\n2 two\n2 two"):
                with self.assertRaises(subprocess.CalledProcessError):
                    run(["all"], "--group=native-runtime", invalid=invalid)
                self.assertEqual((root / "calls").read_text(), "")


class LocalValidation(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        for key in ("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"):
            self.env.pop(key, None)
        self.git("init", "-q")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")
        scripts = self.root / ".github/scripts"
        scripts.mkdir(parents=True)
        for name in ("classify-changes.lua", "compose-integration-matrix.lua"):
            shutil.copyfile(SCRIPTS / name, scripts / name)
        self.base = self.commit("specs/todo/compiler/example.md")

    def git(self, *args):
        return subprocess.check_output(
            ["git", *args], cwd=self.root, env=self.env, text=True
        ).strip()

    def commit(self, *paths):
        for name in paths:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("fixture\n")
        self.git("add", ".")
        self.git("commit", "-qm", "Set up validation input")
        return self.git("rev-parse", "HEAD")

    def plan(self, candidate):
        return json.loads(subprocess.check_output(
            [VALIDATE, "--plan", self.base, candidate], cwd=self.root, env=self.env
        ))

    def test_specs_need_no_platform(self):
        plan = self.plan(self.commit("specs/todo/compiler/another spec.md"))
        self.assertEqual(plan["jobs"]["surfaces"], ["specs"])
        self.assertEqual(plan["linux"], [])
        self.assertEqual(plan["windows"], [])

    def test_tier_changes_reach_both_native_gates(self):
        plan = self.plan(self.commit("tests/compiler/pe/petieruptest.lua"))
        self.assertIn(plan["tierGroup"], ("measurement", "tier-up"))
        self.assertIn(plan["tierGroup"], plan["jobs"]["surfaces"])
        for platform in ("linux", "windows"):
            self.assertTrue(any(leg["kind"] == "gates" for leg in plan[platform]))
        target = plan["windowsTarget"]
        self.assertIn(target, ("x86_64-pc-windows-msvc", "aarch64-pc-windows-gnullvm"))
        self.assertEqual({leg["target"].split("-")[0] for leg in plan["windows"]},
                         {target.split("-")[0]})

    def test_candidate_cannot_replace_the_selection_rules(self):
        candidate = self.commit(
            ".github/scripts/classify-changes.lua",
            ".github/scripts/compose-integration-matrix.lua",
            "src/nupp/compiler/vm/nativeunit.nupp",
        )
        plan = self.plan(candidate)
        self.assertTrue(plan["jobs"]["fixpoint"])
        for platform in ("linux", "windows"):
            legs = plan[platform]
            self.assertTrue(any(leg["kind"] == "gates" for leg in legs))
            self.assertEqual(len(legs), len({leg["id"] for leg in legs}))
            for first in legs:
                if first["shard"] == 1:
                    shards = [leg["shard"] for leg in legs if leg["select"] == first["select"]]
                    self.assertEqual(shards, list(range(1, first["shards"] + 1)))

    def test_wrong_checkout_and_reversed_range_are_unavailable(self):
        candidate = self.commit("src/nupp/compiler/vm/nativeunit.nupp")
        self.git("checkout", "-q", "--detach", self.base)
        for base, head in ((self.base, candidate), (candidate, self.base), (self.base, self.base)):
            result = subprocess.run(
                [VALIDATE, base, head], cwd=self.root, env=self.env, capture_output=True
            )
            self.assertEqual(result.returncode, 2, result.stderr)

    def prepare_host(self):
        """Stub the repository checks so the actual host interface can run."""
        scripts = self.root / ".github/scripts"
        for check in ("required-ci.sh", "merge-suite-timings.sh", "trunk-compiler-keys.sh",
                      "restore-pr-compiler.py", "restore-queue-artifact.sh", "lens-gate.lua"):
            (scripts / f"test-{check}").touch()
        (scripts / "validate-ci-coverage.lua").touch()
        tools = self.root / "scripts"
        tools.mkdir()
        author = tools / "author-checks"
        author.write_text("#!/bin/sh\nexit 0\n")
        author.chmod(0o755)
        self.env["PATH"] = str(tools) + os.pathsep + self.env["PATH"]
        return tools / "nupp-validation-host"

    def test_windows_worker_runs_the_win64_cases(self):
        host = self.prepare_host()
        # Record child arguments outside the tracked files. The worker verifies
        # both commits and the clean Git tree even in this fixture.
        def install(name, command):
            path = self.root / name
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_text("#!/bin/sh\n" + command + "\n")
            path.chmod(0o755)

        install("scripts/nupp-validation-host", r'''case "$1" in
    *-pc-windows-*) export MOCK_TARGET="$1"; bash ;;
    *) cat >/dev/null; echo "validated $1 $3" ;;
esac''')
        install("scripts/stage0-runtime", 'echo "$MOCK_TARGET"')
        install("scripts/cygpath", 'echo "$2"')
        install("scripts/toolchain", 'echo "/unused"')
        install("scripts/core-bridge", 'echo "bridge $*" >> "$CALLS"; echo "/bridge"')
        install("scripts/native-libraries", 'echo "/ffi"')
        install("bin/nupp", 'echo "$* bridge=${NUPP_CORE_BRIDGE:-}" >> "$CALLS"')
        for name in ("scripts/core-cli", ".github/scripts/run-suite-shard.sh",
                     ".github/scripts/test-gpu-conformance-windows.sh", "scripts/setup-win64"):
            install(name, ":")
        candidate = self.commit(".ci-corpus/teal/tl.lua", "tests/compiler/pe/petieruptest.lua")
        calls = self.root / ".git" / "calls"
        self.env.update(CALLS=str(calls), NUPP_LOCAL_WIN64_SETUP=str(host.parent / "setup-win64"))
        result = subprocess.run([VALIDATE, self.base, candidate], cwd=self.root,
                                env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        commands = calls.read_text()
        self.assertEqual(commands.count("--case=petieruptest/"), 2)
        arm = self.plan(candidate)["windowsTarget"].startswith("aarch64")
        self.assertEqual("--win64-contracts" in commands, arm)
        self.assertEqual(commands.count("bridge --test"), 1)
        self.assertEqual(sum(line.startswith("bridge ") for line in commands.splitlines()), 2 if arm else 1)
        tier = next(line for line in commands.splitlines() if "--case=petieruptest/" in line)
        self.assertIn("bridge=/bridge/nupp-core.exe", tier)

    def test_host_must_finish_the_worker(self):
        host = self.prepare_host()
        host.write_text("#!/bin/sh\nbash -n || exit 1\nexit 0\n")
        host.chmod(0o755)
        candidate = self.commit("src/nupp/compiler/vm/nativeunit.nupp")
        result = subprocess.run(
            [VALIDATE, self.base, candidate], cwd=self.root, env=self.env,
            text=True, capture_output=True,
        )
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("Validation incomplete on x86_64-unknown-linux-gnu (host exit 0)", result.stderr)
        target = self.plan(candidate)["windowsTarget"]
        self.assertIn(f"Validation incomplete on {target} (host exit 0)", result.stderr)


if __name__ == "__main__":
    unittest.main()
