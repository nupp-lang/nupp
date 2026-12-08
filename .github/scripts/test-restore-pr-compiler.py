"""Test PR provenance and compiler receipts without GitHub or a compiler build."""

from copy import deepcopy
import hashlib
import importlib.util
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from unittest.mock import patch
import zipfile


SPEC = importlib.util.spec_from_file_location(
    "restore_pr_compiler", Path(__file__).with_name("restore-pr-compiler.py"),
)
RESTORE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RESTORE)
REPOSITORY = "example/nupp"
BASE = "core-dev"
BRANCH = "task/example"
SHA = "a" * 40
PRODUCER = "b" * 40
TREE = "c" * 40
RECEIPT = "platform-image-compiler-key-stage-0"
NAME = "nupp-compiler-linux"
RUN = {
    "id": 10, "path": ".github/workflows/compiler.yml", "event": "push", "status": "completed",
    "conclusion": "success", "head_repository": {"full_name": REPOSITORY},
    "head_branch": BRANCH, "head_sha": PRODUCER,
}
PULL = {
    "number": 28, "state": "open",
    "head": {"repo": {"full_name": REPOSITORY}, "ref": BRANCH, "sha": PRODUCER},
    "base": {"repo": {"full_name": REPOSITORY}, "ref": BASE},
}
ENV = {"GITHUB_REPOSITORY": REPOSITORY, "GITHUB_REF": f"refs/heads/gh-readonly-queue/{BASE}/pr-28-{SHA}",
       "GITHUB_EVENT_NAME": "merge_group", "GITHUB_SHA": SHA, "RUNNER_OS": "Linux"}
SELECTED = "3" * 64
ANCHOR = "1" * 64
PIN = "2" * 64
SELECTED_PATH = f"core-cli/{SELECTED}"
ANCHOR_PATH = f"core-cli/{ANCHOR}"


def bundle(transport, suffix="", receipt=RECEIPT, overrides=None):
    runtime, image = b"anchor runtime", b"anchor image"
    builder = hashlib.sha256(runtime + image).hexdigest()
    files = {"core-cli/current": SELECTED, "core-cli/builder": f"{PIN} {ANCHOR}",
             f"{SELECTED_PATH}/builder": f"core {builder}"}
    for path in (SELECTED_PATH, ANCHOR_PATH):
        files.update({f"{path}/source": "4" * 64, f"{path}/lowering": "5" * 64,
                      f"{path}/format": "nupp-core-cli-1", f"{path}/runtime{suffix}": runtime,
                      f"{path}/compiler.bundle": image})
    files.update(overrides or {})
    tar = io.BytesIO()
    with tarfile.open(fileobj=tar, mode="w") as archive:
        for name, data in files.items():
            if isinstance(data, str):
                data = (data + "\n").encode()
            if data is None:
                continue
            entry = tarfile.TarInfo(name)
            entry.size = len(data)
            archive.addfile(entry, io.BytesIO(data))
    with zipfile.ZipFile(transport, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("compiler-key", receipt + "\n")
        archive.writestr("core-cli.tar", tar.getvalue())
    return tar.getvalue()


class PrCompiler(unittest.TestCase):
    def setUp(self):
        stage = tempfile.TemporaryDirectory()
        self.addCleanup(stage.cleanup)
        root = Path(stage.name)
        self.artifact = root / "fixture.zip"
        self.destination = root / "restored"
        self.pull = deepcopy(PULL)
        self.commit = {"sha": PRODUCER, "tree": {"sha": TREE}}
        self.runs = [RUN]
        self.calls = []

    def request(self, path, *fields):
        self.calls.append((path, fields))
        repo = f"repos/{REPOSITORY}"
        if path == f"{repo}/pulls/28":
            return self.pull
        if path == f"{repo}/git/commits/{PRODUCER}":
            return self.commit
        if path == f"{repo}/actions/workflows/compiler.yml/runs":
            return {"workflow_runs": self.runs}
        if path == f"{repo}/actions/runs/10/artifacts":
            return {"artifacts": [{"id": 11, "name": NAME, "expired": False, "size_in_bytes": 60}]}
        self.fail(f"unexpected GitHub API path: {path}")

    def restore(self, *, windows=False):
        with (patch.dict(os.environ, {**ENV, "RUNNER_OS": "Windows" if windows else "Linux"}),
              patch.object(RESTORE, "current_tree", return_value=TREE),
              patch.object(RESTORE, "api", side_effect=self.request),
              patch.object(RESTORE, "download", side_effect=lambda repo, artifact, path: shutil.copyfile(self.artifact, path))):
            RESTORE.restore(NAME, self.destination, RECEIPT)

    def test_a_rebased_commit_can_reuse_identical_tree_on_linux_and_windows(self):
        for suffix in ("", ".exe"):
            with self.subTest(suffix=suffix):
                expected = bundle(self.artifact, suffix)
                self.restore(windows=bool(suffix))
                self.assertEqual((self.destination / "core-cli.tar").read_bytes(), expected)
                shutil.rmtree(self.destination)
        _, run_filters = self.calls[2]
        self.assertIn(f"head_sha={PRODUCER}", run_filters)
        self.assertIn(f"branch={BRANCH}", run_filters)

    def test_forks_wrong_base_and_changed_trees_are_never_downloaded(self):
        other_repo = deepcopy(PULL)
        other_repo["head"]["repo"]["full_name"] = "some-fork/nupp"
        other_base = deepcopy(PULL)
        other_base["base"]["ref"] = "another-base"
        for pull, tree in ((other_repo, TREE), (other_base, TREE), (PULL, "0" * 40)):
            with self.subTest(pull=pull["head"], tree=tree):
                self.pull = pull
                self.commit["tree"]["sha"] = tree
                with self.assertRaisesRegex(RESTORE.HandoffMiss, "differs from the merge candidate"):
                    self.restore()
                self.assertFalse(self.destination.exists())
        self.assertTrue(all("/actions/" not in path for path, _ in self.calls))

    def test_require_the_correct_successful_branch_compiler_workflow(self):
        for overrides in ({"head_sha": SHA}, {"head_branch": "unrelated"},
                          {"status": "in_progress"}, {"conclusion": "failure"}, {"event": "pull_request"},
                          {"path": ".github/workflows/unrelated.yml"},
                          {"head_repository": {"full_name": "some-fork/nupp"}}):
            with self.subTest(overrides=overrides):
                self.runs = [{**RUN, **overrides}]
                with self.assertRaisesRegex(RESTORE.HandoffMiss, "archive is missing"):
                    self.restore()
        self.assertTrue(all("/artifacts" not in path for path, _ in self.calls))

    def test_wrong_receipt_and_unproven_generations_do_not_publish(self):
        for receipt, overrides in (("another-runner-image", {}),
                                   (RECEIPT, {"core-cli/builder": f"{PIN} {SELECTED}"}),
                                   (RECEIPT, {f"{ANCHOR_PATH}/source": "0" * 64}),
                                   (RECEIPT, {f"{ANCHOR_PATH}/lowering": "0" * 64}),
                                   (RECEIPT, {f"{ANCHOR_PATH}/runtime": b"changed runtime"}),
                                   (RECEIPT, {f"{SELECTED_PATH}/compiler.bundle": None}),
                                   (RECEIPT, {f"{SELECTED_PATH}/COMPILER.BUNDLE": b"ambiguous"}),
                                   (RECEIPT, {"core-cli/../../escape": b"bad"})):
            with self.subTest(receipt=receipt, overrides=overrides):
                bundle(self.artifact, receipt=receipt, overrides=overrides)
                with self.assertRaises((ValueError, KeyError)):
                    self.restore()
                self.assertFalse(self.destination.exists())

    def test_transport_and_tar_are_bounded(self):
        bounded = self.destination.parent / "bounded"
        with self.assertRaises(ValueError):
            RESTORE.copy_bounded(io.BytesIO(b"a" * 20), bounded, 10)
        self.assertLessEqual(bounded.stat().st_size, 10)
        with (patch.object(RESTORE, "MAX_DOWNLOAD", 10),
              self.assertRaisesRegex(RESTORE.HandoffMiss, "metadata exceeds the download limit")):
            self.restore()
        self.assertFalse(self.destination.exists())
        bundle(self.artifact)
        with patch.object(RESTORE, "MAX_TAR", 5), self.assertRaises(ValueError):
            self.restore()
        self.assertFalse(self.destination.exists())

    def test_current_tree_requires_the_checked_out_candidate(self):
        sha, tree = subprocess.check_output(
            ["git", "rev-parse", "HEAD", "HEAD^{tree}"], text=True,
        ).splitlines()
        self.assertEqual(RESTORE.current_tree(sha), tree)
        with self.assertRaises(ValueError):
            RESTORE.current_tree(SHA)

    def test_checkout_failure_falls_back_to_the_normal_build(self):
        result = subprocess.run(
            [sys.executable, SPEC.origin, NAME, str(self.destination), RECEIPT],
            env={**os.environ, **ENV}, text=True, capture_output=True, check=True,
        )
        self.assertIn("Preparing the compiler normally", result.stdout)
        self.assertIn("checkout differs from the current merge candidate", result.stdout)
        self.assertFalse(self.destination.exists())

    def test_download_deadline_interrupts_stalled_streams(self):
        launch = subprocess.Popen
        for child in ("import time; time.sleep(10)", "import os, time; os.close(1); time.sleep(10)"):
            with self.subTest(child=child):
                def stalled_download(command, **options):
                    return launch([sys.executable, "-c", child], **options)

                started = time.monotonic()
                with (patch.object(RESTORE, "DOWNLOAD_SECONDS", 0.15),
                      patch.object(RESTORE.subprocess, "Popen", side_effect=stalled_download),
                      self.assertRaisesRegex(RESTORE.HandoffMiss, "transfer exceeded 0.15 seconds")):
                    RESTORE.download("repos/example/nupp", {"id": 11}, self.artifact)
                self.assertLess(time.monotonic() - started, 4)


if __name__ == "__main__":
    unittest.main()
