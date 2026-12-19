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

tools=$(mktemp -d)
trap 'rm -rf "$tools"' EXIT
cat > "$tools/tripwire.c" <<'C'
#include <stdio.h>
#include <stdlib.h>

int main (void) {
  const char *trace = getenv("NUPP_RUST_TRIPWIRE");
  FILE *log = trace == NULL ? NULL : fopen(trace, "a");

  if (log != NULL) {
    fputs("A Rust tool was invoked\n", log);
    fclose(log);
  }

  return 97;
}
C
clang "$tools/tripwire.c" -o "$tools/tripwire.exe"
export NUPP_RUST_TRIPWIRE="$(cygpath -m "$tools/rust-tool.log")"
for tool in cargo rustc rustup cargo-c; do
    cp "$tools/tripwire.exe" "$tools/$tool.exe"
done
export PATH="$tools:$PATH"
status=0
sh scripts/core-self-build core "$input/runtime.exe" "$input/compiler.bundle" "$output" || status=$?
if [ -e "$tools/rust-tool.log" ]; then
    cat "$tools/rust-tool.log" >&2
    exit 1
fi
echo 'No Rust tool invoked'
test "$status" = 0
test ! -e "$output/.catalog-facts-incompatible"
test "$(head -c 8 "$output/compiler.bundle")" = NUPPCORE
test -s "$output/catalog-facts"
(cd "$output" && sha256sum runtime.exe compiler.bundle catalog-facts > stage.sha256)
