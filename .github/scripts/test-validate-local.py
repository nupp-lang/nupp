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
                        # Also exercise the Linux sampler on short and failing
                        # shards. An orphan would keep the capture pipes open.
                        cwd=root, env=dict(os.environ, GITHUB_ACTIONS="true", TIMINGS="absent",
                                           FAIL=fail, INVALID_DEAL=invalid),
                        check=True, capture_output=True, timeout=60,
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

    def install(self, name, command):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("#!/bin/sh\nset -eu\n" + command + "\n")
        path.chmod(0o755)

    def test_windows_worker_runs_the_win64_cases(self):
        host = self.prepare_host()
        # Record child arguments outside the tracked files. The worker verifies
        # both commits and the clean Git tree even in this fixture.
        self.install("scripts/nupp-validation-host", r'''case "$1" in
    *-pc-windows-*) export MOCK_TARGET="$1"; bash ;;
    *) cat >/dev/null; echo "validated $1 $3" ;;
esac''')
        self.install("scripts/stage0-runtime", 'echo "$MOCK_TARGET"')
        self.install("scripts/cygpath", 'echo "$2"')
        self.install("scripts/toolchain", 'echo "/unused"')
        self.install("scripts/core-bridge", 'echo "bridge $*" >> "$CALLS"; echo "/bridge"')
        self.install("scripts/native-libraries", 'echo "/ffi"')
        self.install("bin/nupp", 'echo "$* bridge=${NUPP_CORE_BRIDGE:-}" >> "$CALLS"')
        for name in ("scripts/core-cli", ".github/scripts/run-suite-shard.sh",
                     ".github/scripts/test-gpu-conformance-windows.sh", "scripts/setup-win64"):
            self.install(name, ":")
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

    def test_local_strength_needs_a_result_for_every_case(self):
        script = SCRIPTS.parents[1] / "scripts/test-strength"
        cases = self.root / "cases"
        cases.write_text("example/first\nexample/second\n")
        self.install("bin/nupp", 'exit "$RESULT"')

        def run(seconds, status, *options):
            return subprocess.run(
                ["sh", script, cases, str(seconds), *options], cwd=self.root,
                env=dict(self.env, RESULT=str(status)), capture_output=True, text=True
            )

        hosted = run(0, 1)
        self.assertEqual(hosted.returncode, 0)
        self.assertIn("Not reached", hosted.stdout)
        for seconds, status, expected in ((0, 1, 2), (30, 142, 2), (30, 127, 2),
                                          (30, 0, 1), (30, 1, 0)):
            with self.subTest(seconds=seconds, status=status):
                result = run(seconds, status, "--require-all")
                self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
                if expected == 0:
                    self.assertEqual(result.stdout.count("fails on the base: pass"), 2)

    def test_linux_checks_new_cases_on_the_base_and_rejects_a_failed_bootstrap(self):
        self.prepare_host()
        self.install("bin/nupp", '''
if [ "$1" = --version ] && [ "$(git rev-parse HEAD)" = "$EXPECTED" ]; then
    test "$BROKEN" = no
fi''')
        self.install("scripts/core-cli", 'test "$1" = current')
        self.install("scripts/nupp-validation-host", '''
if [ "$1" != aarch64-unknown-linux-gnu ]; then
    cat >/dev/null
    echo "validated $1 $3"
    exit 0
fi
export EXPECTED="$2" NUPP_LOCAL_BUILD_LOCK=/shared/slot
bash''')
        self.install("scripts/flock", '''
test "$5" = /shared/slot
shift 5
test "$1" = ./bin/nupp
test "$2" = --version
git rev-parse HEAD >> "$CALLS.boot"
exec "$@"''')
        self.install("scripts/stage0-runtime", 'echo aarch64-unknown-linux-gnu')
        self.install("scripts/author-checks", '''
while [ "$#" -gt 0 ]; do
    if [ "$1" = --list-cases ]; then
        printf '%s\\n' example/first example/second > "$2"
        exit 0
    fi
    shift
done''')
        self.install("scripts/test-strength", '''
test "$(git rev-parse HEAD)" = "$EXPECTED"
test "$(cat 'tests/new case.lua')" = fixture
test "$NUPP_CORE_AUTO_REBUILD" = 0
test "$3" = --require-all
cat "$1" > "$CALLS"''')
        (self.root / "scripts/test-strength").chmod(0o644)
        self.install("scripts/core-bridge", ":")
        self.install("scripts/toolchain", "echo /unused")
        self.install(".github/scripts/run-suite-shard.sh", ":")
        self.base = self.commit(".ci-corpus/teal/tl.lua")
        candidate = self.commit("tests/new case.lua")
        calls = self.root / ".git" / "calls"
        self.env.update(CALLS=str(calls))
        for broken, code in (("yes", 2), ("no", 0)):
            result = subprocess.run([VALIDATE, self.base, candidate], cwd=self.root,
                                    env=dict(self.env, BROKEN=broken), text=True, capture_output=True)
            self.assertEqual(result.returncode, code, result.stdout + result.stderr)
            self.assertEqual(self.git("worktree", "list", "--porcelain").count("worktree "), 1)
            if code:
                self.assertFalse(calls.exists())
        self.assertEqual(calls.with_suffix(".boot").read_text().splitlines(), [self.base, self.base, candidate])
        self.assertEqual(calls.read_text(), "example/first\nexample/second\n")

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
