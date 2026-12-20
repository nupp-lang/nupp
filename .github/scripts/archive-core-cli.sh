#!/usr/bin/env bash
# Share the compiler and the three chunks used for test discovery. The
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
for file in "$dir/nupp.lua.chunk" "$dir/tests_groups.lua.chunk"; do
    [[ -f $file && -s $file && ! -L $file ]] || exit 0
done
# The runner is loaded as text. Its name includes the source digest.
# Omit the optimization if another text chunk has the same source length.
size=$(wc -c < ../tests/run.lua | tr -d '[:space:]')
runner=
for file in "$dir"/text-*.chunk; do
    [[ -f $file && ! -L $file && ${file##*/} =~ ^text-([0-9a-f]{16})\.chunk$ ]] || continue
    read -r header < "$file" || continue
    [[ $header == "nupp-core-chunk ${BASH_REMATCH[1]} $size" ]] || continue
    [[ -z $runner ]] || exit 0
    runner=$file
done
if [[ -n $runner ]]; then
    tar -rf "$archive" "$dir/nupp.lua.chunk" "$dir/tests_groups.lua.chunk" "$runner"
fi
