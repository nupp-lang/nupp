"""Time new emitter processes with the ordinary launcher's persistent script cache."""

import hashlib
import json
import os
import subprocess
import sys
import time
from pathlib import Path

from generations import Generations

scripts = Path(__file__).resolve().parent
work, source_root, builder, prepared = (
    Path(argument).resolve() for argument in sys.argv[1:5]
)
scratch = Path(os.environ.get("NUPP_BENCH_DISK_RESULTS", work / "disk-trial"))
resident = sys.argv[5:] == ["resident"]
if resident:
    scratch = scratch.with_name(scratch.name + "-resident")
scratch.mkdir()
scope = scratch / "projection"
subprocess.run(
    [sys.executable, scripts / "projection.py", source_root, scope], check=True
)
# A separate instance of the writable compiler checkout owns this edit during the test.
file = source_root / "src/nupp/compiler/check/unused.nupp"
original = file.read_text()
guard = 'if tok.text:sub(1, 1) == "_" then'
assert original.count(guard) == 1 and '== "probe_" then' not in original
cache = scratch / "script-cache"
cache.mkdir()
env = dict(
    os.environ,
    NUPP_COMPILER_ROOT=str(source_root),
    NUPP_RUNTIME="core",
    NUPP_CORE_CATALOG="1",
    NUPP_CACHE_HOME=str(scratch / "cache"),
    NUPP_CORE_CHUNK_CACHE=str(cache),
    NUPP_CHECK_JOBS="1",
)
generations = Generations(scratch / "installed", prepared)
fingerprints = {
    r["prefix"]: r["sha256"]
    for r in json.loads((work / "logs/trial.json").read_text())["resident"]
}
rows = []
emit_command = [
    builder / "runtime",
    builder / "compiler.bundle",
    "/dev/null",
    "/dev/null",
    "run",
    scripts / "emit.lua",
]
builder_options = env | {
    "NUPP_CORE_COMPILER": str(builder / "compiler.bundle"),
    "NUPP_CORE_RUNTIME": str(builder / "runtime"),
}
service = None
try:
    if resident:
        t = time.monotonic()
        service = subprocess.Popen(
            emit_command,
            cwd=scope,
            env=builder_options,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
        )
        assert service.stdout.readline().strip() == "ready"
        service.stdin.write(str(scratch / "base.chunk") + "\n")
        service.stdin.flush()
        assert service.stdout.readline().strip() == "done"
        (work / "logs/projection-warmup.json").write_text(
            json.dumps({"seconds": time.monotonic() - t}) + "\n"
        )
    for i, prefix in enumerate(["probe_", "draft_", "spare_", "other_"]):
        project = scratch / f"case-{i}"
        (project / "src").mkdir(parents=True)
        (project / "nupp.lua").write_text('return {include = {"src"}}\n')
        (project / "src/main.nupp").write_text(
            "".join("local " + key + "result = 42\n" for key in fingerprints)
            + "print(11)\n"
        )
        out = scratch / "edited.chunk"
        t = time.monotonic()
        file.write_text(
            original.replace(
                guard,
                'if tok.text:sub(1, 1) == "_" or tok.text:sub(1, 6) == "'
                + prefix
                + '" then',
            )
        )
        if service:
            service.stdin.write(str(out) + "\n")
            service.stdin.flush()
            assert service.stdout.readline().strip() == "done"
        else:
            subprocess.run(
                emit_command,
                cwd=scope,
                env=builder_options | {"NUPP_BENCH_CHUNK_OUT": str(out)},
                capture_output=True,
                check=True,
            )
        t1 = time.monotonic()
        gen = generations.publish(out)
        opts = env | {
            "NUPP_CORE_COMPILER": str(gen / "compiler.bundle"),
            "NUPP_CORE_RUNTIME": str(gen / "runtime"),
            "NUPP_BENCH_COMPILER_PATCH": str(gen / "replacement.chunk"),
        }
        p = subprocess.run(
            [
                gen / "runtime",
                gen / "compiler.bundle",
                "/dev/null",
                "/dev/null",
                "check",
                "--deny",
                "unused-binding",
                "--json",
            ],
            cwd=project,
            env=opts,
            capture_output=True,
            check=False,
        )
        t2 = time.monotonic()
        assert hashlib.sha256(out.read_bytes()).hexdigest() == fingerprints[prefix]
        expected = sorted(
            "nothing uses " + key + "result" for key in fingerprints if key != prefix
        )
        assert (
            p.returncode == 1
            and sorted(d["message"] for d in json.loads(p.stdout)["diagnostics"])
            == expected
        )
        rows.append(
            {"prefix": prefix, "seconds": t2 - t, "emit": t1 - t, "launch": t2 - t1}
        )
        print(rows[-1], flush=True)
    (
        work / "logs" / ("projection-resident.json" if resident else "disk-trial.json")
    ).write_text(json.dumps(rows, indent=2) + "\n")
finally:
    file.write_text(original)
    if service:
        service.stdin.close()
        service.wait(timeout=30)
