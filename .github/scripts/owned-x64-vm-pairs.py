import argparse
import json
import os
import random
import statistics
import subprocess
import sys
from pathlib import Path


EXPECTED = {
    "fib": 832040,
    "loops": 761038,
    "tables": 487886131,
    "strings": 5281858,
    "records": 800000,
    "closures": 499892,
}


def write_source(source: Path, destination: Path) -> None:
    fixture = source.read_text(encoding="utf-8")
    workload_definitions, _ = fixture.split("for _, workload in ipairs(workloads) do", 1)
    destination.write_text(
        workload_definitions
        + """local cli = require("io.cli")
local args = assert(cli.args as {string}?)
local chosen = args[1]
for _, workload in ipairs(workloads) do
    if workload.name == chosen then
        workload.run()
        collectgarbage("collect")
        collectgarbage("stop")
        local start = os.monotonic()
        local checksum = workload.run()
        local elapsed = os.monotonic() - start
        collectgarbage("restart")
        print(("%s %d %.9f"):format(workload.name, checksum, elapsed))
        return
    end
end
error("unknown workload", 0)
""",
        encoding="utf-8",
    )


def measure(runtime: Path, bundle: Path, case: str) -> float:
    result = subprocess.run(
        [str(runtime), str(bundle), "/dev/null", "/dev/null", case],
        env=dict(os.environ, BENCH_SCALE="1", NUPP_ALLOCATION_SITES="0", NUPP_ALLOCATION_STATS="0"),
        timeout=240,
        capture_output=True,
        text=True,
    )
    if result.returncode:
        raise RuntimeError(f"{runtime} exited {result.returncode} for {case}: {result.stderr.strip()}")
    name, checksum, elapsed = result.stdout.strip().split()
    if name != case or int(checksum) != EXPECTED[case]:
        raise ValueError(f"{runtime} gave {result.stdout.strip()!r} for {case}")
    duration = float(elapsed)
    if duration <= 0:
        raise ValueError(f"{runtime} gave a nonpositive duration for {case}")
    return duration


def run_pairs(options: argparse.Namespace) -> None:
    runtimes = {"generatedC": options.generated_c.resolve(), "owned": options.owned.resolve()}
    bundle = options.bundle.resolve()
    randomizer = random.Random(921)
    cases = options.case or list(EXPECTED)
    samples = {case: [] for case in cases}
    options.output.mkdir(parents=True)
    with (options.output / "pairs.jsonl").open("w", encoding="utf-8") as receipts:
        for number in range(options.pairs):
            workload_order = cases.copy()
            randomizer.shuffle(workload_order)
            runtime_order = list(runtimes)
            if number % 2:
                runtime_order.reverse()
            for case in workload_order:
                durations = {kind: measure(runtimes[kind], bundle, case) for kind in runtime_order}
                record = {"case": case, "pair": number + 1, "first": runtime_order[0], **durations}
                samples[case].append(durations)
                receipts.write(json.dumps(record) + "\n")
                receipts.flush()
                print(json.dumps(record), flush=True)

    for case, pairs in samples.items():
        ratios = [pair["owned"] / pair["generatedC"] for pair in pairs]
        resampled = sorted(
            statistics.median(randomizer.choices(ratios, k=len(ratios))) for _ in range(10000)
        )
        summary = {
            "case": case,
            "pairs": len(pairs),
            "generatedC": statistics.median(pair["generatedC"] for pair in pairs),
            "owned": statistics.median(pair["owned"] for pair in pairs),
            "ratio": statistics.median(ratios),
            "interval95": [resampled[249], resampled[9749]],
        }
        print(json.dumps(summary))


def main() -> None:
    if len(sys.argv) == 4 and sys.argv[1] == "--write-source":
        write_source(Path(sys.argv[2]), Path(sys.argv[3]))
        return

    parser = argparse.ArgumentParser()
    parser.add_argument("--pairs", type=int, default=6)
    parser.add_argument("--case", choices=EXPECTED, action="append")
    parser.add_argument("generated_c", type=Path)
    parser.add_argument("owned", type=Path)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("output", type=Path)
    options = parser.parse_args()
    if options.pairs < 1:
        parser.error("--pairs must be positive")
    run_pairs(options)


if __name__ == "__main__":
    main()
