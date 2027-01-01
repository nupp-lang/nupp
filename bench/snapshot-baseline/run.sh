#!/bin/sh
# Builds the full-capture baseline and runs it once from a scratch directory.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R "$here/package.nupp" "$here/nupp.lua" "$here/src" "$work/"
cd "$work"
"$root/bin/nupp" build > build.log 2>&1 || { cat build.log; exit 1; }
./build/baseline "$@"
