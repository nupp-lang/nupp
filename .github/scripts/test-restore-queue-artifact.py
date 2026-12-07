"""Exercise cross-ref handoff with isolated GitHub API and downloads."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


RESTORE = Path(__file__).with_name("restore-queue-artifact.sh").resolve()
SHA = "7" * 40
RUN = ["50", ".github/workflows/compiler.yml", "merge_group", "success",
       "example/nupp", "gh-readonly-queue/core-dev/pr-8-base", SHA]
PRIOR_REF = "gh-readonly-queue/core-dev/pr-8-" + "8" * 40
CURRENT_REF = "refs/heads/gh-readonly-queue/core-dev/pr-8-" + "9" * 40
PROOF = "ci-fixpoint-receipt"
GH = """
import json
import os
from pathlib import Path
import sys

root = Path(os.environ["FIXTURE"])
fixture = json.loads((root / "fixture.json").read_text())
with (root / "calls").open("a") as calls:
    calls.write(" ".join(sys.argv[1:]) + "\\n")
if sys.argv[1] == "api":
    if fixture.get("apiError"):
        raise SystemExit(1)
    api = next(arg for arg in sys.argv if arg.startswith("repos/"))
    if api.endswith("/actions/artifacts"):
        rows = fixture["previous"]
    elif "/actions/runs/" in api:
        rows = [fixture["producers"][api.rsplit("/", 1)[1]]]
    else:
        rows = fixture["runs"]
    for row in rows:
        print("\\t".join(row))
else:
    files = fixture["downloads"].get(sys.argv[3])
    if not files:
        raise SystemExit(1)
    target = Path(sys.argv[sys.argv.index("--dir") + 1])
    target.mkdir()
    for name, contents in files.items():
        (target / name).write_text(contents)
"""


class QueueArtifact(unittest.TestCase):
    def restore(self, runs, downloads, *, ref="refs/heads/core-dev", event="push",
                receipt="compiler-key", key="compiler-for-this-stage", payload="core-cli.tar",
                api_error=False, prior=None):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            env = {**os.environ, "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                   "FIXTURE": str(root), "GITHUB_REPOSITORY": "example/nupp",
                   "GITHUB_SHA": SHA, "GITHUB_RUN_ID": "99", "GITHUB_REF": ref,
                   "GITHUB_EVENT_NAME": event, "ImageOS": "ubuntu24", "ImageVersion": "test",
                   "RUNNER_ARCH": "ARM64", "NUPP_VM_AUTO_LINK": "0"}
            previous, producers = [], {}
            artifact = "nupp-archive"
            if prior:
                previous_ref, producer_repository, same_inputs = prior
                revision = self.proof_revision(root)
                if not same_inputs:
                    workflow = root / ".github/workflows/compiler.yml"
                    workflow.write_text(workflow.read_text().replace('run: proof', 'run: new-proof'))
                    self.commit(root)
                key = subprocess.check_output(
                    ["bash", ".github/scripts/fixpoint-key.sh"], cwd=root, env=env, text=True,
                ).strip()
                artifact = key
                previous = [["51", previous_ref, revision]]
                producers = {"51": [*RUN[1:4], producer_repository, previous_ref, revision]}
                downloads = {"51": {PROOF: key + "\n"}}
            (root / "fixture.json").write_text(json.dumps({
                "runs": runs, "downloads": downloads, "apiError": api_error,
                "previous": previous, "producers": producers,
            }))
            gh = root / "gh"
            gh.write_text(f"#!{sys.executable}\n" + GH)
            gh.chmod(0o755)
            destination = root / "restored"
            result = subprocess.run(
                ["bash", str(RESTORE), artifact, str(destination), receipt, key, payload],
                cwd=root, env=env,
                check=True, capture_output=True, text=True,
            )
            calls = (root / "calls").read_text().splitlines() if (root / "calls").exists() else []
            download_ids = [line.split()[2] for line in calls if line.startswith("run download ")]
            restored = destination / payload
            contents = restored.read_text() if restored.exists() else None
            return contents, download_ids, result.stdout

    def commit(self, root):
        subprocess.run(["git", "add", "."], cwd=root, check=True)
        subprocess.run(
            ["git", "-c", "user.name=Test", "-c", "user.email=test@example.com",
             "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "commit", "-qm", "Test fixture"],
            cwd=root, check=True,
        )
        return subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip()

    def proof_revision(self, root):
        subprocess.run(["git", "init", "-q"], cwd=root, check=True)
        scripts = root / ".github/scripts"
        scripts.mkdir(parents=True)
        shutil.copyfile(RESTORE.with_name("fixpoint-key.sh"), scripts / "fixpoint-key.sh")
        workflow = root / ".github/workflows/compiler.yml"
        workflow.parent.mkdir()
        workflow.write_text("env:\n  SETTING: test\njobs:\n  fixpoint:\n    run: proof\n")
        revision = self.commit(root)
        (root / "README.md").write_text("Unrelated candidate change\n")
        self.commit(root)
        return revision

    def test_only_the_successful_same_commit_queue_run_is_eligible(self):
        runs = []
        for field, value in [(1, ".github/workflows/another.yml"), (2, "push"),
                             (3, "failure"), (4, "fork/nupp"),
                             (5, "gh-readonly-queue/main/pr-8-base"), (6, "8" * 40)]:
            row = RUN.copy()
            row[0], row[field] = str(field), value
            runs.append(row)
        runs.extend([["99", *RUN[1:]], RUN])
        contents, ids, output = self.restore(runs, {"50": {
            "compiler-key": "compiler-for-this-stage\n", "core-cli.tar": "bundle",
        }})
        self.assertEqual((contents, ids), ("bundle", ["50"]))
        self.assertIn("successful merge-queue run 50", output)

    def test_wrong_build_mode_or_missing_archive_falls_through(self):
        contents, ids, _ = self.restore([RUN, ["51", *RUN[1:]], ["52", *RUN[1:]]], {
            "50": {"compiler-key": "another-stage\n", "core-cli.tar": "wrong"},
            "51": {"compiler-key": "compiler-for-this-stage\n"},
            "52": {"compiler-key": "compiler-for-this-stage\n", "core-cli.tar": "bundle"},
        })
        self.assertEqual((contents, ids), ("bundle", ["50", "51", "52"]))

    def test_queue_can_restore_a_proof_for_the_same_inputs(self):
        contents, ids, _ = self.restore(
            [RUN], {"50": {"ci-fixpoint-receipt": "proof-key\n"}},
            ref="refs/heads/gh-readonly-queue/core-dev/pr-8-base", event="merge_group",
            receipt="ci-fixpoint-receipt", key="proof-key", payload="ci-fixpoint-receipt",
        )
        self.assertEqual((contents, ids), ("proof-key\n", ["50"]))

    def test_api_and_archive_misses_allow_the_ordinary_build(self):
        self.assertEqual(self.restore([RUN], {}, api_error=True), (None, [], ""))
        self.assertEqual(self.restore([RUN], {}), (None, ["50"], ""))
        self.assertEqual(self.restore([RUN], {}, event="schedule"), (None, [], ""))

    def test_reuses_previous_candidate_proof_when_only_unrelated_files_changed(self):
        for previous_ref in (PRIOR_REF, PRIOR_REF.replace("pr-8-", "pr-9-")):
            with self.subTest(previous_ref=previous_ref):
                contents, ids, output = self.restore(
                    [], {}, ref=CURRENT_REF, event="merge_group", receipt=PROOF, payload=PROOF,
                    prior=(previous_ref, "example/nupp", True),
                )
                self.assertRegex(contents, r"^nupp-fixpoint-v1-[0-9a-f]{64}\n$")
                self.assertEqual(ids, ["51"])
                self.assertIn("identical proof inputs", output)

    def test_rejects_previous_candidate_with_different_recipe_base_or_repository(self):
        for prior in [(PRIOR_REF, "example/nupp", False),
                      (PRIOR_REF.replace("/core-dev/", "/main/"), "example/nupp", True),
                      (PRIOR_REF, "fork/nupp", True)]:
            with self.subTest(prior=prior):
                self.assertEqual(self.restore(
                    [], {}, ref=CURRENT_REF, event="merge_group", receipt=PROOF, payload=PROOF,
                    prior=prior,
                ), (None, [], ""))


if __name__ == "__main__":
    unittest.main()
