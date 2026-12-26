#!/usr/bin/env python3
"""Counts a process's retired instructions and cycles, for the gate fixtures.

    bench/gates/fixtures/counters.py COUNTS COMMAND...

Runs COMMAND with its output untouched and exits as it did, then writes
`{"instructions": N, "cycles": N}` to COUNTS, or `null` when this host has no
counter to read. A fixture written in Python uses `prefix` and `read` itself.

The counts come from `/usr/bin/time -l` on macOS and `perf stat` on Linux,
which counts user mode alone. macOS leaves out child processes, so COMMAND is
the measured binary and never a shell or a launcher. They cover the whole
process, start-up included, so they compare one Nupp build with another on the
same machine at the same sizes, and nothing else.
"""

import functools
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

PERF = ("perf", "stat", "-x", ",", "-e", "instructions:u,cycles:u", "-o")


def parse(text):
    """The counts in `time -l` or `perf stat -x,` output, or None."""
    counts = {}
    for name, pattern in (
        ("instructions", r"^\s*(\d+)(?:\s+instructions retired|,[^,]*,instructions(?::u)?,)"),
        ("cycles", r"^\s*(\d+)(?:\s+cycles elapsed|,[^,]*,cycles(?::u)?,)"),
    ):
        found = re.search(pattern, text, re.MULTILINE)
        if found is None or int(found.group(1)) == 0:
            return None
        counts[name] = int(found.group(1))

    return counts


def read(path):
    """The counts a command run behind `prefix(path)` left, or None."""
    path = Path(path)

    return parse(path.read_text()) if path.exists() else None


def command(path):
    if sys.platform == "darwin":
        return ["/usr/bin/time", "-l", "-o", str(path)]

    return [*PERF, str(path), "--"]


@functools.lru_cache(maxsize=None)
def available():
    """Whether a counter opens here, which many virtual machines refuse."""
    with tempfile.TemporaryDirectory() as scratch:
        path = Path(scratch) / "counts"
        try:
            subprocess.run([*command(path), "true"], capture_output=True, check=True)
        except (OSError, subprocess.CalledProcessError):
            return False

        return read(path) is not None


def prefix(path):
    """What to put before a command so that its counts land in `path`."""
    Path(path).unlink(missing_ok=True)

    return command(path) if available() else []


def main():
    if len(sys.argv) < 3:
        sys.exit("usage: bench/gates/fixtures/counters.py COUNTS COMMAND...")
    with tempfile.TemporaryDirectory() as scratch:
        path = Path(scratch) / "counts"
        code = subprocess.run([*prefix(path), *sys.argv[2:]]).returncode
        Path(sys.argv[1]).write_text(json.dumps(read(path)) + "\n")

    sys.exit(code if code >= 0 else 128 - code)


if __name__ == "__main__":
    main()
