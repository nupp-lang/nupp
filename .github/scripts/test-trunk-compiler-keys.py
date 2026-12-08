"""Exercise the ancestor compiler lookup against a fixed list of markers."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).with_name("trunk-compiler-keys.sh")
FAMILY = "nupp-corecli-v3-Linux-ARM64-pin-aarch64-unknown-linux-gnu-ubuntu24-"
MARKER = "nupp-corecli-at-v1-" + FAMILY
A, B, C, D = ("a" * 40), ("b" * 40), ("c" * 40), ("d" * 40)


def keys(markers, commits):
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as listing:
        listing.write("".join(line + "\n" for line in markers))
    try:
        env = dict(os.environ, MARKERS=listing.name, TRUNK_COMMITS=" ".join(commits))
        result = subprocess.run(
            ["bash", str(SCRIPT), FAMILY], env=env, check=True, capture_output=True, text=True
        )
    finally:
        os.unlink(listing.name)
    return result.stdout.splitlines()


class TrunkCompilerKeys(unittest.TestCase):
    def test_nearest_ancestor_comes_first(self):
        markers = [MARKER + C + "-20251201.1-newer", MARKER + A + "-20251201.1-old", MARKER + B + "-20251201.1-mid"]
        self.assertEqual(keys(markers, [B, A]), [FAMILY + "20251201.1-mid", FAMILY + "20251201.1-old"])

    def test_a_commit_that_is_not_an_ancestor_is_never_used(self):
        self.assertEqual(keys([MARKER + C + "-20251201.1-newer"], [A, B]), [])

    def test_newest_marker_for_a_commit_wins_and_repeats_collapse(self):
        markers = [MARKER + A + "-2-second", MARKER + A + "-1-first", MARKER + B + "-2-second"]
        self.assertEqual(keys(markers, [A, B]), [FAMILY + "2-second"])

    def test_at_most_three(self):
        markers = [MARKER + commit + "-1-" + commit[0] for commit in (A, B, C, D)]
        self.assertEqual(len(keys(markers, [A, B, C, D])), 3)

    def test_another_family_is_ignored(self):
        other = "nupp-corecli-at-v1-nupp-corecli-v3-Windows-X64-pin-x86_64-pc-windows-msvc-win22-"
        self.assertEqual(keys([other + A + "-1-x"], [A]), [])


if __name__ == "__main__":
    unittest.main()
