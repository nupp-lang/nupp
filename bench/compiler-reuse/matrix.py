import json
import os
import subprocess
import sys
from pathlib import Path

root = Path.cwd()
base = root / "build/reuse"
peer = Path(os.environ["NUPP_BENCH_PEER"])


def call(args, cwd=root):
    subprocess.run(args, cwd=cwd, check=True)


def measure(label, cache="default-cache", extra=(), cwd=root):
    call([sys.executable, str(base / "measure.py"), label, cache, *extra], cwd)


def archive_dir(path, dest):
    if path.is_dir():
        path.rename(dest)


reference = base / "anchor"
call(
    [
        "sh",
        "scripts/core-cli",
        "install",
        str(reference / "runtime"),
        str(reference / "compiler.bundle"),
    ]
)
pkg = root / ".nupp/core-cli" / (root / ".nupp/core-cli/current").read_text().strip()
(base / "builder").write_text(str(pkg))
archive_dir(root / "build/core-guest-programs", base / "seed-guest-state")
archive_dir(root / "build/cache", base / "helper-project-cache")
archive_dir(peer / "build/cache", base / "peer-helper-project-cache")
file = root / "src/nupp/cli/internal/terminal.nupp"
original = file.read_text()
body = original.replace(
    'value ~= "" and value ~= "0"', 'value ~= "" and value ~= "0" and value ~= "false"'
)
layout = original.replace(
    "    strong: function(string): string\n    faint: function(string): string",
    "    faint: function(string): string\n    strong: function(string): string",
)
assert body != original and layout != original
try:
    measure("cold")

    def launch(label, checkout):
        env = dict(
            os.environ,
            NUPP_CORE_CLI_STORE=str(base / "generations"),
            NUPP_CACHE_HOME=str(base / "default-cache"),
        )
        with (base / "logs" / (label + ".log")).open("w") as log:
            subprocess.run(
                ["/usr/bin/time", "-lp", "./bin/nupp", "--version"],
                cwd=checkout,
                env=env,
                stdout=log,
                stderr=subprocess.STDOUT,
                check=True,
            )

    launch("launcher-noop", root)
    measure("noop")
    for label, source in [("body", body), ("layout", layout)]:
        file.write_text(source)
        (base / (label + ".patch")).write_bytes(
            subprocess.check_output(["git", "diff", "--", str(file)])
        )
        measure(label)
    file.write_text(original)
    # Prime the existing checked-piece writer under the identical builder and four lanes.
    # This switch only changes cold discovery dispatch.
    measure("prime", "retained-cache", ["NUPP_CORE_DISCOVERY_PROBE=0"])
    measure("retained-noop", "retained-cache")
    file.write_text(body)
    measure("retained-body", "retained-cache")
    file.write_text(layout)
    measure("retained-layout", "retained-cache")
    file.write_text(original)
    # Give the second checkout both the populated shared store and available local caches.
    for relative in ["build/core-guest-programs/out", "build/cache"]:
        src, dst = root / relative, peer / relative
        if src.exists() and not dst.exists():
            dst.parent.mkdir(parents=True, exist_ok=True)
            call(["cp", "-cRp", str(src), str(dst)])
    measure("peer", "retained-cache", cwd=peer)
    launch("launcher-peer", peer)
    archive_dir(peer / "build/core-guest-programs/out", base / "peer-warm-guest-state")
    archive_dir(peer / "build/cache", base / "peer-warm-project-cache")
    measure("peer-fresh", "peer-empty", cwd=peer)
finally:
    file.write_text(original)


# The launcher also installs metadata. Compare all 25 self-build products.
def outputs(label):
    return json.loads((base / "logs" / (label + ".json")).read_text())["outputs"]


for baseline, candidate in [
    ("noop", "prime"),
    ("noop", "retained-noop"),
    ("body", "retained-body"),
    ("layout", "retained-layout"),
]:
    assert outputs(baseline) == outputs(candidate), (baseline, candidate)
assert all(outputs("cold")[k] == v for k, v in outputs("noop").items())
assert outputs("body")["compiler.bundle"] != outputs("noop")["compiler.bundle"]
assert outputs("layout")["compiler.bundle"] != outputs("noop")["compiler.bundle"]

assert outputs("peer") == outputs("peer-fresh")
