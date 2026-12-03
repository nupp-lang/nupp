"""Collect the measurements only after the complete product comparison succeeds."""

import hashlib
import json
import re
import sys
from pathlib import Path

work = Path(sys.argv[1])
logs = work / "logs"


def read(name):
    return json.loads((logs / (name + ".json")).read_text())


def elapsed(name):
    text = (logs / (name + ".log")).read_text()
    return float(re.search(r"^real\s+([.\d]+)", text, re.MULTILINE)[1])


def counts(row):
    return {
        "status": row["status"],
        "diagnostics": len(row["diagnostics"]),
        "checked": row["timing"]["compiledModules"],
        "reused": row["timing"]["reusedModules"],
        "workers": row["timing"].get("parallel", {}).get("workers"),
    }


comparison = read("product-comparison")
assert not comparison["differences"] and comparison["fresh"] == comparison["overlay"]
trial = read("trial")
controls = trial["controls"]
record = {
    "compilerSource": "d8dc9456d463666c59838b7e7e20572e837389a0",
    "host": "macOS 26.6, Apple M5 Pro, 18 cores, 48 GiB",
    "metric": "Seconds from writing the changed checker source to completion of a fresh native compiler process giving the expected check diagnostics.",
    "basePreparationSeconds": elapsed("prepare"),
    "freshSelfBuildSeconds": elapsed("fresh"),
    "overlaySelfBuildSeconds": elapsed("selfhost"),
    "fullProjectEmitterWarmupSeconds": trial["preparation"],
    "fullProjectResidentMedianSeconds": trial["medianSeconds"],
    "fullProjectResident": trial["resident"],
    "newEmitterWithoutScriptCache": trial["cold"],
    "tenFileProjectionNewProcess": read("disk-trial"),
    "tenFileProjectionResidentWarmupSeconds": read("projection-warmup")["seconds"],
    "tenFileProjectionResident": read("projection-resident"),
    "parallelCheck": {k: counts(v) for k, v in controls["parallel"].items()},
    "switchProjectCache": {
        k: counts(v)
        for k, v in controls["sharedProjectCache"].items()
        if isinstance(v, dict)
    },
    "reverseSwitch": {k: counts(v) for k, v in controls["reverse"].items()},
    "rejectedSourceEdit": controls["failedEdit"],
    "freshAndOverlayBytecodeListing": controls["bc"],
    "freshAndOverlayProgramOutput": controls["run"],
    "preparedBundleSha256": hashlib.sha256(
        (work / "prepared/compiler.bundle").read_bytes()
    ).hexdigest(),
    "byteIdenticalSelfBuildProducts": comparison["fresh"],
}
print(json.dumps(record, indent=2))
