import importlib.util
from pathlib import Path
import unittest


spec = importlib.util.spec_from_file_location(
    "prune_merge_queue_runs", Path(__file__).with_name("prune-merge-queue-runs.py")
)
pruner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pruner)

REPO = "owner/project"
BRANCH = "gh-readonly-queue/core-dev/pr-269-" + "a" * 40
HEAD = "b" * 40
RUN = {
    "id": 7,
    "event": "merge_group",
    "path": pruner.WORKFLOW,
    "status": "in_progress",
    "head_repository": {"full_name": REPO},
    "head_branch": BRANCH,
    "head_sha": HEAD,
}
EXACT_REF = [{"ref": f"refs/heads/{BRANCH}", "object": {"sha": HEAD}}]


class MergeQueuePruneTest(unittest.TestCase):
    def exercise(self, responses, expected, runs=(RUN,), branch=BRANCH):
        queried = []
        cancelled = []
        ref_responses = iter(responses)

        def read(path, *options):
            queried.append((path, options))
            if path.endswith("/runs"):
                return [{"workflow_runs": list(runs)}]
            return next(ref_responses)

        pruner.prune(REPO, branch, lambda repo, run_id: cancelled.append((repo, run_id)), read)
        self.assertEqual(cancelled, expected)
        self.assertEqual(list(ref_responses), [])
        return queried

    def test_deleted_ref_and_diverged_head(self):
        queried = self.exercise(
            [[{"ref": f"refs/heads/{BRANCH}-different"}], {"status": "diverged"}, []], [(REPO, 7)]
        )
        self.assertIn(f"branch={BRANCH}", queried[0][1])
        self.assertEqual(queried[1], (f"repos/{REPO}/git/matching-refs/heads/{BRANCH}", ()))
        self.assertEqual(queried[2], (f"repos/{REPO}/compare/{HEAD}...core-dev?per_page=1", ()))
        self.assertEqual(queried[3], queried[1])

    def test_live_ref(self):
        self.exercise([EXACT_REF], [])

    def test_recreated_ref(self):
        recreated = [{"ref": f"refs/heads/{BRANCH}", "object": {"sha": "c" * 40}}]
        self.exercise([[], {"status": "behind"}, recreated], [])

    def test_landed_head(self):
        for status in ("ahead", "identical"):
            with self.subTest(status=status):
                self.exercise([[], {"status": status}], [])

    def test_failed_or_incomplete_reads(self):
        for responses in ([None], [[{}]], [[], None], [[], {"status": "behind"}, None]):
            with self.subTest(responses=responses):
                self.exercise(responses, [])

    def test_active_and_workflow_filters(self):
        self.exercise(
            [],
            [],
            [
                dict(RUN, status="completed"),
                dict(RUN, event="push"),
                dict(RUN, event="schedule"),
                dict(RUN, event="workflow_dispatch"),
                dict(RUN, path="other.yml"),
                dict(RUN, head_repository={"full_name": "fork/project"}),
                dict(RUN, head_branch=BRANCH.replace("269", "270")),
            ],
        )

    def test_sweep_deduplicates_runs_returned_by_multiple_status_queries(self):
        queried = self.exercise([[], {"status": "behind"}, []], [(REPO, 7)], branch="")
        self.assertEqual(len([path for path, _ in queried if path.endswith("/runs")]), len(pruner.LIVE_STATUSES))

    def test_unrelated_deletion_does_not_call_the_api(self):
        self.assertEqual(self.exercise([], [], branch="task/keep-running"), [])

    def test_listing_failure_discards_partial_results(self):
        pages = iter([[{"workflow_runs": [RUN]}], None])
        pruner.prune(REPO, "", lambda *_: self.fail("Canceled after an API failure"), lambda *_: next(pages))
        self.assertEqual(list(pages), [])

    def test_malformed_listing_discards_partial_results(self):
        for invalid_page in (None, {}, {"workflow_runs": {}}, {"workflow_runs": [None]}):
            with self.subTest(invalid_page=invalid_page):
                pages = [{"workflow_runs": [RUN]}, invalid_page]
                pruner.prune(REPO, BRANCH, lambda *_: self.fail("Canceled after a malformed response"), lambda *_: pages)


if __name__ == "__main__":
    unittest.main()
