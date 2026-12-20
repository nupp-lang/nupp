#!/bin/sh
# Builds the closure fixtures as core binaries and reports what each package
# carries: every file with its size, the compression modules its bundle
# names, and the libraries and notices staged beside it. Each fixture is
# built in a fresh copy so no earlier build is reused.
#
#     bench/compression/closure.sh [OUTPUT_DIRECTORY]
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${1:-$ROOT/build/bench/compression-closure}
FIXTURES="$ROOT/bench/compression/closure"
MODULES='nupp.compression nupp.compression.contracts nupp.runtime.provider.nativecompression nupp.runtime.provider.zstd nupp.runtime.core.compressioncodec io.http nupp.io.http'

mkdir -p "$OUT"
for fixture in hello compression http; do
    project="$OUT/$fixture"
    if [ -e "$project" ]; then
        echo "closure: $project already exists; name a fresh output directory" >&2
        exit 1
    fi
    mkdir -p "$project"
    cp -R "$FIXTURES/$fixture/." "$project/"
    (cd "$project" && NUPP_RUNTIME=core "$ROOT/bin/nupp" build -q)
    generation=$(find "$project/build/binary.core" -mindepth 1 -maxdepth 1 -type d)
    printf '== %s: %s\n' "$fixture" "$("$project/build/binary")"
    (cd "$generation" && find . -type f | LC_ALL=C sort | while read -r file; do
        printf '%10d  %s\n' "$(wc -c < "$file")" "${file#./}"
    done)
    printf '%10d  total\n' "$(cd "$generation" && find . -type f -exec cat {} + | wc -c)"
    for module in $MODULES; do
        if grep -aqF "$module" "$generation/binary.bundle"; then
            printf 'bundle names %s\n' "$module"
        fi
    done
done
