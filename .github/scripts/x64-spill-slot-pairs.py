"""Compare baseline and packed spill slots on the same native runtime input."""

import argparse
import json
import math
import os
import statistics
import subprocess
import time
from pathlib import Path

CHECKSUMS = {"closures": 499892, "records": 800000}


def write_source(source: Path, destination: Path) -> None:
    fixture = source.read_text(encoding="utf-8")
    definitions, _ = fixture.split("for _, workload in ipairs(workloads) do", 1)
    destination.write_text(
        definitions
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


def measure(runtime: Path, bundle: Path, case: str, receipt: Path) -> dict:
    result = subprocess.run(
        [str(runtime), str(bundle), os.devnull, os.devnull, case],
        env=dict(os.environ, BENCH_SCALE="1", NUPP_CORE_JIT="0",
                 NUPP_ALLOCATION_SITES="0", NUPP_ALLOCATION_STATS="0"),
        timeout=240, capture_output=True, text=True,
    )
    receipt.with_suffix(".stdout").write_text(result.stdout)
    receipt.with_suffix(".stderr").write_text(result.stderr)
    result.check_returncode()
    name, checksum, elapsed = result.stdout.strip().split()
    duration = float(elapsed)
    if name != case or int(checksum) != CHECKSUMS[case] or not math.isfinite(duration) or duration <= 0:
        raise ValueError(f"invalid {case} result in {receipt.with_suffix('.stdout')}")
    return {"checksum": int(checksum), "elapsedMs": duration}


def check(runtime: Path, compiler: Path, source: Path, project: Path, receipt: Path) -> dict:
    project.mkdir()
    subprocess.run(["tar", "-xf", str(source), "-C", str(project)], check=True)
    env = dict(
        os.environ, NUPP_COMPILER_ROOT=str(project), NUPP_CORE_RUNTIME=str(runtime),
        NUPP_CORE_COMPILER=str(compiler), NUPP_CHECK_JOBS="1", NUPP_CORE_JIT="0",
        NUPP_CACHE_DIR=str(project / "shared-cache"),
        NUPP_CORE_CHUNK_CACHE=str(project / "chunk-cache"),
    )
    start = time.monotonic_ns()
    result = subprocess.run(
        [str(runtime), str(compiler), os.devnull, os.devnull, "check", "--json",
         "src/nupp/compiler/s0/allocate.nupp"],
        cwd=project, env=env, timeout=240, capture_output=True, text=True,
    )
    duration = (time.monotonic_ns() - start) / 1_000_000
    receipt.with_suffix(".json").write_text(result.stdout)
    receipt.with_suffix(".stderr").write_text(result.stderr)
    result.check_returncode()
    report = json.loads(result.stdout)
    compiled = report["timing"]["compiledModules"]
    if not report["ok"] or compiled <= 0:
        raise ValueError(f"cold check did not compile modules in {receipt.with_suffix('.json')}")
    return {"elapsedMs": duration, "compiledModules": compiled,
            "reusedModules": report["timing"]["reusedModules"], "diagnostics": report["diagnostics"]}


def compare(baseline: Path, packed: Path, workload: Path, compiler: Path, scratch: Path, evidence: Path) -> None:
    scratch.mkdir()
    evidence.mkdir(exist_ok=True)
    source = scratch / "source.tar"
    with source.open("wb") as archive:
        subprocess.run(["git", "archive", "--format=tar", "HEAD"], stdout=archive, check=True)
    for case, count in (("closures", 3), ("records", 3), ("compiler-check", 2)):
        ratios = []
        for pair in range(count):
            order = [("baseline", baseline), ("packed", packed)]
            if pair % 2:
                order.reverse()
            row = {"workload": case, "pair": pair + 1, "first": order[0][0]}
            for name, runtime in order:
                label = f"{case}-{pair + 1}-{name}"
                receipt = evidence / label
                if case == "compiler-check":
                    row[name] = check(runtime, compiler, source, scratch / label, receipt)
                else:
                    row[name] = measure(runtime, workload, case, receipt)
            if case == "compiler-check":
                for field in ("compiledModules", "reusedModules", "diagnostics"):
                    if row["baseline"][field] != row["packed"][field]:
                        raise ValueError(f"paired compiler checks disagree on {field} in pair {pair + 1}")
            row["ratio"] = row["packed"]["elapsedMs"] / row["baseline"]["elapsedMs"]
            ratios.append(row["ratio"])
            print(json.dumps(row), flush=True)
        print(json.dumps({"workload": case, "medianPackedOverBaseline": statistics.median(ratios)}), flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    write = commands.add_parser("write-source")
    write.add_argument("source", type=Path)
    write.add_argument("destination", type=Path)
    run = commands.add_parser("compare")
    for argument in ("baseline", "packed", "workload", "compiler", "scratch", "evidence"):
        run.add_argument(argument, type=Path)
    options = parser.parse_args()
    if options.command == "write-source":
        write_source(options.source, options.destination)
    else:
        compare(options.baseline.resolve(), options.packed.resolve(), options.workload.resolve(),
                options.compiler.resolve(), options.scratch.resolve(), options.evidence.resolve())


if __name__ == "__main__":
    main()
