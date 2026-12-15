#!/usr/bin/env python3
"""Hold the SDL3 bindings to the pinned headers and run the device suites live."""
import argparse
import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import zipfile

ROOT = Path(__file__).resolve().parents[2]


def module(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(name, loader)
    result = importlib.util.module_from_spec(spec)
    loader.exec_module(result)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path)
    parser.add_argument("--archive", type=Path,
                        help="a Linux archive scripts/sdl3-linux-build made, used in place of the pinned one")
    parser.add_argument("--receipt", type=Path, default=ROOT / "build/sdl3-conformance/receipt.json")
    args = parser.parse_args()
    sdl3 = module("sdl3_provision", ROOT / "scripts/sdl3")
    output = args.receipt.parent
    output.mkdir(parents=True, exist_ok=True)
    times = {}
    start = time.perf_counter()
    target = sdl3.host_target()
    if args.archive:
        # A Linux library built in this job, before one is published and pinned.
        unpacked = output / "sdl3"
        with zipfile.ZipFile(args.archive) as archive:
            archive.extractall(unpacked)
        library = unpacked / "lib/libSDL3.so.0"
    else:
        cache = args.cache or sdl3.cache_home()
        source = os.environ.get("NUPP_HOST_SOURCE_DIR")
        offline = os.environ.get("NUPP_HOST_OFFLINE", "").lower() in {"1", "true", "yes", "on"}
        library = sdl3.provision(target, cache, Path(source) if source else None, offline)
    times["sdl3ProvisionMs"] = (time.perf_counter() - start) * 1000
    probe = output / ("abi.exe" if os.name == "nt" else "abi")
    compiler = os.environ.get("NUPP_CC") or shutil.which("cc") or shutil.which("gcc") or shutil.which("clang")
    if not compiler:
        raise ValueError("a C compiler is required for the test-only header ABI probe")
    # scripts/sdl3 installs the library under lib/ and its headers under
    # include/SDL3 beside it, on every target.
    include = library.parents[1] / "include"
    if not (include / "SDL3/SDL.h").is_file():
        raise ValueError(f"no SDL3 headers at {include}")
    start = time.perf_counter()
    subprocess.run([compiler, "-std=c11", "-Wall", "-Wextra", "-Werror", "-I", str(include),
                    str(ROOT / "tests/fixtures/sdl3/abi.c"), "-o", str(probe)], cwd=ROOT, check=True)
    abi = output / "abi.json"
    with abi.open("w") as stream:
        subprocess.run([str(probe.resolve())], cwd=ROOT, check=True, stdout=stream)
    times["headerAbiProbeMs"] = (time.perf_counter() - start) * 1000
    env = dict(os.environ, NUPP_CORE_AUTO_REBUILD="0", NUPP_REQUIRE_SDL3="1",
               NUPP_SDL3_LIBRARY=str(library.resolve()), NUPP_SDL3_ABI=str(abi.resolve()))
    start = time.perf_counter()
    result = subprocess.run(["sh", str(ROOT / "bin/nupp"), "test", "--group=device"], cwd=ROOT, env=env)
    times["deviceSuitesMs"] = (time.perf_counter() - start) * 1000
    pins = json.loads((ROOT / "scripts/sdl3.pins.json").read_text())
    record = pins["targets"].get(target, {})
    receipt = {"schemaVersion": 1, "target": target, "sdl3Version": pins["version"],
               "archiveSha256": record.get("sha256") if not args.archive else None,
               "builtInJob": bool(args.archive),
               "exitCode": result.returncode, "phases": times}
    args.receipt.write_text(json.dumps(receipt, indent=2) + "\n")
    print(json.dumps(receipt))
    return result.returncode


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, subprocess.CalledProcessError) as problem:
        sys.exit(f"sdl3-conformance: {problem}")
