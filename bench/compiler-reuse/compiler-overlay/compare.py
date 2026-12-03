"""Compare every regular product, including the runtime and compiler bundle."""

import hashlib
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])


def inventory(directory):
    return {
        str(p.relative_to(directory)): hashlib.sha256(p.read_bytes()).hexdigest()
        for p in sorted(directory.rglob("*"))
        if p.is_file()
    }


fresh, patched = (inventory(root / key) for key in ("fresh", "selfhost"))
assert fresh and "compiler.bundle" in fresh and "runtime" in fresh
diffs = sorted(
    k for k in fresh.keys() | patched.keys() if fresh.get(k) != patched.get(k)
)
(root / "logs/product-comparison.json").write_text(
    json.dumps({"differences": diffs, "fresh": fresh, "overlay": patched}, indent=2)
    + "\n"
)
if diffs:
    raise SystemExit("different build products: " + ", ".join(diffs))
print(f"All {len(fresh)} products match. Compiler bundle {fresh['compiler.bundle']}")
