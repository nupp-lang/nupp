# Hosted comparison of two allocator policies on the same checked runtime.
import json
import os
import statistics
import subprocess
import sys
import time
from pathlib import Path

EXPECTED = {"closures": 499892}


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


def check(runtime: Path, compiler: Path, cache: Path) -> float:
    env = dict(
        os.environ,
        NUPP_COMPILER_ROOT=str(Path.cwd()),
        NUPP_CORE_RUNTIME=str(runtime),
        NUPP_CORE_COMPILER=str(compiler),
        NUPP_CACHE_DIR=str(cache),
        NUPP_CHECK_JOBS="1",
    )
    start = time.monotonic()
    result = subprocess.run(
        [str(runtime), str(compiler), "/dev/null", "/dev/null", "check", "--json",
         "src/nupp/compiler/s0/allocate.nupp"],
        env=env, capture_output=True, text=True, timeout=240, check=True,
    )
    elapsed = time.monotonic() - start
    report = json.loads(result.stdout)
    if not report["ok"] or report["timing"]["compiledModules"] == 0:
        raise ValueError("the compiler did not complete a cold check")
    print(json.dumps({"compiledModules": report["timing"]["compiledModules"], "cache": str(cache)}), file=sys.stderr)
    return elapsed


def main() -> None:
    if sys.argv[1] == "--write-source":
        write_source(Path(sys.argv[2]), Path(sys.argv[3]))
        return
    baseline, candidate, bundle, compiler, scratch = [Path(arg).resolve() for arg in sys.argv[1:]]
    for workload, pairs in (("closures", 3), ("compiler-check", 2)):
        receipts = []
        for pair in range(pairs):
            order = [("baseline", baseline), ("callAware", candidate)]
            if pair % 2:
                order.reverse()
            row = {"workload": workload, "pair": pair + 1, "first": order[0][0]}
            for name, executable in order:
                if workload == "closures":
                    row[name] = measure(executable, bundle, workload)
                else:
                    row[name] = check(executable, compiler, scratch / f"{pair + 1}-{name}")
            row["ratio"] = row["callAware"] / row["baseline"]
            receipts.append(row)
            print(json.dumps(row), flush=True)
        print(json.dumps({"workload": workload, "medianRatio": statistics.median(row["ratio"] for row in receipts)}))


if __name__ == "__main__":
    main()
