#!/bin/bash
# Runs a Linux core seed on Amazon Linux 2023, whose glibc is 2.34 and which
# has no ICU here, as scripts/toolchain checks a seed before it uses one.
set -euo pipefail

[ "$#" -eq 1 ] && [ -f "$1" ] || { echo "usage: check-linux-seed.sh ARCHIVE" >&2; exit 2; }
root=$(cd "$(dirname "$0")/../.." && pwd)
seed=$(mktemp -d)
trap 'rm -rf "$seed"' EXIT
tar -xzf "$1" -C "$seed"

docker run --rm --network none -v "$root:/src:ro" -v "$seed:/seed:ro" -w /seed \
    -e NUPP_COMPILER_ROOT=/src public.ecr.aws/amazonlinux/amazonlinux:2023 bash -euc '
    for file in ./runtime lib/*; do
        [ ! -L "$file" ] || continue
        case "$file" in *.txt) continue ;; esac
        missing=$(LD_LIBRARY_PATH=/seed/lib ldd "$file" 2>&1 | grep "not found" || true)
        [ -z "$missing" ] || { echo "$file: $missing" >&2; failed=1; }
    done
    [ -z "${failed:-}" ]
    said=$(./runtime 2>&1 || true)
    case "$said" in *"nupp-core: usage: nupp-core BUNDLE INPUT OUTPUT"*) ;; *) echo "$said" >&2; exit 1 ;; esac
    help=$(./runtime compiler.bundle /dev/null /dev/null --help)
    case "$help" in *Usage:*) ;; *) echo "$help" >&2; exit 1 ;; esac
    echo "the seed runs on $(. /etc/os-release && echo "$PRETTY_NAME")"
'
