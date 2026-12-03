#!/bin/sh
set -eu
root=$(pwd)
base="$root/build/reuse"
for name in c-control-a c-control-b; do
    dir="$base/$name"
    mkdir -p "$dir"
    cp -cRp "$base/c-input/." "$dir/"
    (
        cd "$dir"
        sdk=$(xcrun --sdk macosx --show-sdk-path)
        cc=$(xcrun --sdk macosx --find clang)
        set -- -target arm64-apple-macos11.0 -isysroot "$sdk" -flto=thin -std=c11 -O2 -g0 -fno-builtin -fwrapv -fno-strict-aliasing -ffp-contract=off -w -I. -I"$root/native/corec"
        "$cc" "$@" -c "$dir/weakindex.c" -o absolute.o
        "$cc" "$@" -c ./weakindex.c -o relative.o
        "$cc" "$@" -S -emit-llvm "$dir/weakindex.c" -o absolute.ll
        "$cc" "$@" -MM ./weakindex.c > weakindex.d
        shasum -a 256 absolute.o relative.o
        head -3 absolute.ll
    )
done
cmp "$base/c-control-a/relative.o" "$base/c-control-b/relative.o"
if cmp -s "$base/c-control-a/absolute.o" "$base/c-control-b/absolute.o"; then exit 1; fi
python3 - "$base" "$root" <<'PY'
import collections
import json
import statistics
import subprocess
import sys
from pathlib import Path

base, root = map(Path, sys.argv[1:])
source = base / "c-input"
compiler = subprocess.check_output(["xcrun", "--sdk", "macosx", "--find", "clang"], text=True).strip()
sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
fanout = collections.Counter()
counts = []
for unit in sorted(source.glob("*.c")):
    command = [compiler, "-target", "arm64-apple-macos11.0", "-isysroot", sdk,
               "-I.", "-I" + str(root / "native/corec"), "-MM", "./" + unit.name]
    dependencies = subprocess.check_output(command, cwd=source, text=True).split()
    headers = {Path(token).name for token in dependencies if token.endswith(".h")}
    fanout.update(headers)
    counts.append(len(headers))
facts = {"units": len(counts), "medianHeaders": statistics.median(counts),
         "maxHeaders": max(counts), "topHeaders": fanout.most_common(12)}
(base / "logs/c-headers.json").write_text(json.dumps(facts, indent=2))
PY
