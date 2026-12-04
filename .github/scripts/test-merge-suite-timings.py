"""Exercise partial lanes, reruns, and a new run's shared timing snapshot."""

import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "timings", Path(__file__).with_name("merge-suite-timings.py")
)
timings = importlib.util.module_from_spec(spec)
spec.loader.exec_module(timings)


class SuiteHistory(unittest.TestCase):
    def test_two_runs_keep_each_lane_and_platform(self):
        with tempfile.TemporaryDirectory() as work:
            base = Path(work)
            history, first, second = (base / suffix for suffix in ("history", "first", "second"))
            windows = history / "Windows-X64.json"
            linux = history / "Linux-ARM64.json"
            for lane in ("shell", "shared", "isolated"):
                timings.write(first / f"suite-timings-1-windows-{lane}-1" / windows.name,
                              {"suites": {lane: 10}, "cases": {lane: {"initial": 8}}})
            timings.write(first / "suite-timings-1-linux-shell-1" / linux.name,
                          {"suites": {"shell": 3}})
            timings.merge(history, first)
            snapshot = timings.timing_record(windows)
            self.assertEqual(snapshot["suites"], {"shell": 10, "shared": 10, "isolated": 10})
            for attempt in (2, 11):
                runner = base / "runner.json"
                timings.write(runner, {
                    "suites": {**snapshot["suites"], "shell": attempt},
                    "cases": {**snapshot["cases"], "shell": {"initial": 8, "additional": attempt}},
                })
                data = timings.changes(windows, runner)
                self.assertEqual(data["suites"], {"shell": attempt})
                timings.write(second / f"suite-timings-{attempt}-windows-shell-1" / windows.name, data)
            timings.write(second / "suite-timings-2-windows-shell-2" / windows.name,
                          {"cases": {"shell": {"initial": 99}}})
            timings.merge(history, second)
            updated = timings.timing_record(windows)
            self.assertEqual(updated["suites"], {"shell": 11, "shared": 10, "isolated": 10})
            self.assertEqual(updated["cases"]["shell"], {"initial": 99, "additional": 11})
            self.assertEqual(timings.timing_record(linux)["suites"], {"shell": 3})

    def test_invalid_weights_are_discarded(self):
        self.assertEqual(timings.durations({
            "valid": 2, "zero": 0, "negative": -2, "boolean": True, "nan": float("nan"),
            "huge": 10 ** 500, "text": "3",
        }), {"valid": 2})


if __name__ == "__main__":
    unittest.main()
