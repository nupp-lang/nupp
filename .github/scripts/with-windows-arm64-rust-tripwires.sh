#!/bin/bash
# Fail a native Windows build if it invokes a Rust tool.
set -euo pipefail

tools=$(mktemp -d)
trap 'rm -rf "$tools"' EXIT
cat > "$tools/tripwire.c" <<'C'
#include <stdio.h>
#include <stdlib.h>

int main (void) {
  const char *trace = getenv("CI_NATIVE_RUST_TRIPWIRE");
  FILE *log = trace == NULL ? NULL : fopen(trace, "a");

  if (log != NULL) {
    fputs("A Rust tool was invoked\n", log);
    fclose(log);
  }

  return 97;
}
C
clang "$tools/tripwire.c" -o "$tools/tripwire.exe"
export CI_NATIVE_RUST_TRIPWIRE="$(cygpath -m "$tools/rust-tool.log")"
for tool in cargo rustc rustup cargo-c; do
    cp "$tools/tripwire.exe" "$tools/$tool.exe"
done
export PATH="$tools:$PATH"
status=0
"$@" || status=$?
if [ -e "$tools/rust-tool.log" ]; then
    cat "$tools/rust-tool.log" >&2
    exit 1
fi
echo 'No Rust tool invoked'
exit "$status"
