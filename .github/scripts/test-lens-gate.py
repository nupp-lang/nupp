"""Hold the lens gate to the merge queue.

`.github/workflows/lens-gate.yml` names its jobs for the lens and graph
contexts the ruleset can require. On any event but `merge_group` those check
runs would satisfy the contexts on a PR head that no lens reviewed, so its
`on:` block must stay exactly the one below. The file is the Avoozl
repo-setup skill's `lens-gate.yml`, copied byte for byte.
"""
from pathlib import Path
import re
import unittest

WORKFLOW = Path(__file__).resolve().parents[1] / "workflows" / "lens-gate.yml"
EXPECTED = "on:\n  merge_group:\n"


def trigger_block(text):
    """The top-level `on:` block, from its line to the next top-level key."""
    match = re.search(r"^on:.*?(?=^\S)", text, re.MULTILINE | re.DOTALL)
    return match.group(0) if match else None


class LensGate(unittest.TestCase):
    def test_runs_only_in_the_merge_queue(self):
        text = WORKFLOW.read_text()
        self.assertEqual(trigger_block(text), EXPECTED)
        self.assertEqual(len(re.findall(r"^(on|\"on\"|'on'|true):", text, re.MULTILINE)), 1)

    def test_reads_a_second_trigger(self):
        text = "name: x\non:\n  merge_group:\n  pull_request:\njobs:\n"
        self.assertNotEqual(trigger_block(text), EXPECTED)


if __name__ == "__main__":
    unittest.main()
