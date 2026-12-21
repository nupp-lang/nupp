#!/bin/bash
# Build one native Windows ARM64 stage from the pin or the preceding stage.
set -euo pipefail

test "$(sh scripts/stage0-runtime --host)" = aarch64-pc-windows-gnullvm
[[ "$(clang -dumpmachine)" == aarch64-* ]]
export NUPP_TOOLCHAIN_DIR="$(cygpath -u "${NUPP_TOOLCHAIN_DIR:-$PWD/.nupp-cache/toolchain}")"

input=$1
output=$2
if [ "$input" = pin ]; then
    input=$(sh scripts/toolchain core-seed)
    input=$(cygpath -u "$input")
fi
test -s "$input/runtime.exe"
test -s "$input/compiler.bundle"

bash .github/scripts/with-windows-arm64-rust-tripwires.sh \
    sh scripts/core-self-build core "$input/runtime.exe" "$input/compiler.bundle" "$output"
# The pin may predate a runtime operation. This pair only builds the
# next stage, which must match its own runtime before it can be selected.
if [ -e "$output/.catalog-facts-incompatible" ]; then
    cat "$output/.catalog-facts-incompatible" >&2
    [ "$1" = pin ] || exit 1
    echo "Using the seed output only as a private builder" >&2
fi
test "$(head -c 8 "$output/compiler.bundle")" = NUPPCORE
test -s "$output/catalog-facts"
(cd "$output" && sha256sum runtime.exe compiler.bundle catalog-facts > stage.sha256)
