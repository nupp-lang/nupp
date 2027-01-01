#!/usr/bin/env python3
"""Compare adopted Nupp and checked C loops on Apple Silicon."""

import argparse
from collections import defaultdict
import os
from pathlib import Path
import platform
import resource
import shlex
import shutil
import statistics
import struct
import subprocess
import tempfile
import time


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
TARGETS = ("arm64", "x86_64")
WORKLOADS = ("total", "frequent")
CHECKS = [(0, 0), (0, 0), (35, 0), (36, 0), (28, 0), (52, 0),
          (0, 3), (0, 4), (0, 0), (7540113804746346429, 0), (0, 5)]


def output(*command, **kwargs):
    return subprocess.check_output(command, text=True, **kwargs).strip()


def compile_nupp(scratch, rounds, trips):
    env = dict(os.environ, NUPP_CORE_AUTO_REBUILD="0", NUPP_COMPILER_ROOT=str(ROOT),
               SCOREBOARD_DIR=str(scratch.relative_to(ROOT)), SCOREBOARD_ROUNDS=str(rounds),
               SCOREBOARD_TRIPS=str(trips))
    print(output(ROOT / "bin/nupp", "--version", cwd=ROOT, env=env))
    measurements = defaultdict(list)
    sizes = defaultdict(dict)
    sites = defaultdict(dict)
    for line in output(ROOT / "bin/nupp", "run", HERE / "build.nupp",
                       cwd=ROOT, env=env).splitlines():
        kind, target, *values = line.split()
        if kind == "compile":
            measurements[target].append(tuple(float(value) / 1000 for value in values))
        elif kind == "size":
            name, size = values
            sizes[target][name.split(".")[-1]] = int(size)
        elif kind == "site":
            identity, offset = map(int, values)
            sites[target][offset] = identity
    for target in TARGETS:
        if len(measurements[target]) != rounds or len(sizes[target]) != 4:
            raise RuntimeError(f"incomplete Nupp measurements for {target}")
    return measurements, sizes, sites


def function_spans(object_path):
    sections = output("xcrun", "llvm-objdump", "--macho", "--section-headers", object_path)
    text = next(line.split() for line in sections.splitlines() if " __text " in line)
    end = int(text[2], 16) + int(text[3], 16)
    symbols = []
    for line in output("xcrun", "nm", "-n", object_path).splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[1] == "T":
            symbols.append((int(fields[0], 16), fields[2].removeprefix("_")))
    next_addresses = [address for address, _ in symbols[1:]] + [end]
    return {name: upper - address
            for (address, name), upper in zip(symbols, next_addresses)}


def compile_clang(scratch, target, clang, sdk, rounds):
    work = scratch / f"clang-{target}"
    work.mkdir()
    for name in ("loops.c", "weights.c", "loops.h", "Makefile"):
        shutil.copyfile(HERE / name, work / name)
    source = work / "loops.c"
    original = source.read_text()
    if original.count("i == k") != 1:
        raise RuntimeError("expected one Clang branch to edit")
    edited = original.replace("i == k", "i <= k")
    flags = ["-arch", target, "-O2", "-isysroot", sdk, "-Wall", "-Wextra", "-Werror"]
    make = ("/usr/bin/make", "-rR", "-s", "-j1", "CC=" + shlex.quote(clang),
            "CFLAGS=" + shlex.join(flags))
    env = dict(os.environ)
    env.pop("MAKEFLAGS", None)
    env.pop("MFLAGS", None)
    loops = work / "loops.o"
    weights = work / "weights.o"
    run = work / "run"
    changed_run = work / "edit"

    def link(path):
        subprocess.run([clang, *flags, HERE / "probe.c", loops, weights, "-o", path],
                       check=True)

    measurements = []
    for round_number in range(rounds + 1):
        loops.unlink(missing_ok=True)
        weights.unlink(missing_ok=True)
        source.write_text(original)
        start = time.perf_counter()
        subprocess.run(make, cwd=work, env=env, check=True)
        clean = time.perf_counter() - start
        if round_number == 0:
            link(run)
            sizes = function_spans(loops) | function_spans(weights)
        before = (loops.stat().st_mtime_ns, weights.stat().st_mtime_ns)
        source.write_text(edited)
        start = time.perf_counter()
        subprocess.run((*make, "-W", "loops.c"), cwd=work, env=env, check=True)
        edit = time.perf_counter() - start
        after = (loops.stat().st_mtime_ns, weights.stat().st_mtime_ns)
        if not (before[0] < after[0] and before[1] == after[1]):
            raise RuntimeError(f"{target}: edit must rebuild loops.o only")
        if round_number == 0:
            link(changed_run)
        start = time.perf_counter()
        subprocess.run(make, cwd=work, env=env, check=True)
        noop = time.perf_counter() - start
        if (loops.stat().st_mtime_ns, weights.stat().st_mtime_ns) != after:
            raise RuntimeError(f"{target}: no-op rebuilt an object")
        if round_number:
            measurements.append((clean, edit, noop))
    return measurements, sizes, run, changed_run


def run_probe(command, expected, nupp_sites=None):
    before = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
    start = time.perf_counter()
    payload = subprocess.check_output(command)
    wall = time.perf_counter() - start
    user = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime - before
    if nupp_sites is None:
        actual = list(struct.iter_unpack("<qq", payload))
    else:
        actual = []
        for value, status, freed, reserved, offset in struct.iter_unpack("<qqqqq", payload):
            if (status, freed, reserved) != (3 if offset else 2, 0, 0):
                raise RuntimeError(f"unexpected probe status from {command}: {status}")
            actual.append((value, nupp_sites[offset] if offset else 0))
    if actual != expected:
        raise RuntimeError(f"{command}: expected {expected}, got {actual}")
    return user, wall


def median_ms(samples):
    return tuple(statistics.median(values) * 1000 for values in zip(*samples))


def row(label, values):
    print(f"{label:28} " + " ".join(f"{value:9.3f}" for value in values))


def compare(scratch, target, clang, sdk, rounds, trips, nupp_compile, nupp_sizes, sites):
    clang_compile, clang_sizes, clang_run, clang_edit = compile_clang(
        scratch, target, clang, sdk, rounds)
    prefix = scratch / target
    run_probe([clang_run, "check"], CHECKS)
    edited_checks = CHECKS.copy()
    edited_checks[3] = (43, 0)
    for mode, checks in (("check", CHECKS), ("edit", edited_checks)):
        run_probe([f"{prefix}_{mode}_values"], checks[:6], sites)
        run_probe([f"{prefix}_{mode}_overflow"], checks[6:], sites)
    run_probe([clang_edit, "check"], edited_checks)

    print(f"\n{target}" + (" (Rosetta)" if target == "x86_64" else " (native)"))
    print("Compile median ms                 clean      edit     no-op")
    row("Nupp workspace", median_ms(nupp_compile))
    row("Clang build via make", median_ms(clang_compile))
    if nupp_sizes.keys() != clang_sizes.keys():
        raise RuntimeError(f"{target}: function sets differ")
    print("Function bytes                     Nupp     Clang")
    for name in sorted(nupp_sizes):
        print(f"{name:28} {nupp_sizes[name]:9} {clang_sizes[name]:9}")

    print("Execution median ms                user      wall")
    for workload in WORKLOADS:
        value = trips * (trips - 1) // 2 + 7
        if workload == "frequent":
            value += 7 * trips
        expected = [(value, 0)]
        commands = ([f"{prefix}_{workload}"], [clang_run, workload, str(trips)])
        samples = ([], [])
        for round_number in range(rounds + 1):
            for index in (round_number % 2, 1 - round_number % 2):
                elapsed = run_probe(commands[index], expected, sites if index == 0 else None)
                if round_number:
                    samples[index].append(elapsed)
        row(f"{workload} Nupp", median_ms(samples[0]))
        row(f"{workload} Clang", median_ms(samples[1]))
    print("Verified original and edited results, checked overflow sites, and timed outputs.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pilot", action="store_true", help="four short paired samples")
    args = parser.parse_args()
    if (platform.system(), platform.machine()) != ("Darwin", "arm64"):
        parser.error("use a native Apple Silicon process on macOS")
    if subprocess.run(["/usr/bin/arch", "-x86_64", "/usr/bin/true"]).returncode:
        parser.error("Rosetta is required for x86_64 execution")
    clang = output("xcrun", "--find", "clang")
    sdk = output("xcrun", "--sdk", "macosx", "--show-sdk-path")
    rounds, trips = (4, 1_000_000) if args.pilot else (12, 8_000_000)
    print(f"{output('sysctl', '-n', 'machdep.cpu.brand_string')}, macOS {platform.mac_ver()[0]}")
    print(f"Repository {output('git', 'rev-parse', '--short', 'HEAD', cwd=ROOT)}")
    print(output(clang, "--version").splitlines()[0])
    print(f"{sdk}; -O2; {rounds} samples after warmup; {trips:,} trips per execution")
    (ROOT / ".nupp").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / ".nupp", prefix="clang_scoreboard_") as directory:
        scratch = Path(directory).resolve()
        compile_times, sizes, sites = compile_nupp(scratch, rounds, trips)
        for target in TARGETS:
            compare(scratch, target, clang, sdk, rounds, trips,
                    compile_times[target], sizes[target], sites[target])


if __name__ == "__main__":
    main()
