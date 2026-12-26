#!/usr/bin/env bash
# Share the compiler and the two chunks used for test discovery. The
# workers still discover their own tests, check each chunk against its
# source and execute the selected suites with --fresh.
set -euo pipefail
archive=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
tar -C .nupp --exclude=core-cli/chunks -cf "$archive" core-cli

# Only these producers have a matrix of test runners downstream.
case ${GITHUB_JOB:-} in
    build-linux|build-windows-arm64|build-macos) ;;
    *) exit 0 ;;
esac
generation=$(cat .nupp/core-cli/current)
[[ $generation =~ ^[0-9a-f]{64}$ ]] || exit 1
[[ ! -L .nupp/core-cli/chunks && ! -L .nupp/core-cli/chunks/$generation ]] || exit 0
status=0
NUPP_CORE_AUTO_REBUILD=0 ./bin/nupp test --scope=all --lane=shared --list-suites >/dev/null || status=$?
if [[ $(cat .nupp/core-cli/current) != "$generation" ]]; then
    echo 'Discovery changed the compiler generation.' >&2
    exit 1
fi
if (( status != 0 )); then
    echo 'Could not prime discovery. Workers will compile their own runner.' >&2
    exit 0
fi

cd .nupp
dir=core-cli/chunks/$generation
for file in "$dir/nupp.lua.chunk" "$dir/tests_groups.nupp.chunk"; do
    [[ -f $file && -s $file && ! -L $file ]] || exit 0
done
tar -rf "$archive" "$dir/nupp.lua.chunk" "$dir/tests_groups.nupp.chunk"
