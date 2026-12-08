"""Exercise cross-ref handoff with isolated GitHub API and downloads."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


RESTORE = Path(__file__).with_name("restore-queue-artifact.sh").resolve()
SHA = "7" * 40
RUN = ["50", ".github/workflows/compiler.yml", "merge_group", "success",
       "example/nupp", "gh-readonly-queue/core-dev/pr-8-base", SHA]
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
    for row in fixture["runs"]:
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
                api_error=False):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "fixture.json").write_text(json.dumps({
                "runs": runs, "downloads": downloads, "apiError": api_error,
            }))
            gh = root / "gh"
            gh.write_text(f"#!{sys.executable}\n" + GH)
            gh.chmod(0o755)
            destination = root / "restored"
            result = subprocess.run(
                ["bash", str(RESTORE), "nupp-archive", str(destination), receipt, key, payload],
                env={**os.environ, "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                     "FIXTURE": str(root), "GITHUB_REPOSITORY": "example/nupp",
                     "GITHUB_SHA": SHA, "GITHUB_RUN_ID": "99", "GITHUB_REF": ref,
                     "GITHUB_EVENT_NAME": event},
                check=True, capture_output=True, text=True,
            )
            calls = (root / "calls").read_text().splitlines() if (root / "calls").exists() else []
            download_ids = [line.split()[2] for line in calls if line.startswith("run download ")]
            restored = destination / payload
            contents = restored.read_text() if restored.exists() else None
            return contents, download_ids, result.stdout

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


if __name__ == "__main__":
    unittest.main()
