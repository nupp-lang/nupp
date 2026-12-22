#!/usr/bin/env bash
# A trunk archive may cover different CI paths. Ask the compiler itself
# whether its actual inputs match, ignoring the previous runner's timestamps.
set -euo pipefail

dir=$1
expected=${2:-}
target=aarch64-pc-windows-gnullvm
[[ $RUNNER_OS-$RUNNER_ARCH == Windows-ARM64 && -n $ImageOS && -n $ImageVersion ]] || exit 1
[[ $CORE_PINS =~ ^[a-f0-9]{64}$ && -z ${NUPP_CORE_SECOND_STAGE:-} ]] || exit 1
family="nupp-corecli-v4-Windows-ARM64-$CORE_PINS-$target-$ImageOS-"
# A ready PR records stage-0 on every platform. Windows still builds
# stage two with build-from. Prove that relationship with both archives
# from the same successful run before handing off the selected generation.
if [[ ${3:-} == pr ]]; then
    [[ -z $expected && ${GITHUB_EVENT_NAME:-} == merge_group && ! -e $dir ]] || exit 1
    [[ ${CORE_INPUTS:-} =~ ^[a-f0-9]{64}$ && ${WINDOWS_STAGE_KEY:-} =~ ^nupp-windows-arm64-stage-one-v1-[a-f0-9]{64}$ ]] || exit 1
    node .github/scripts/restore-pr-compiler.mjs "nupp-compiler-v1-$family" "$dir" \
        "$family$ImageVersion-$CORE_INPUTS-stage-0" "$WINDOWS_STAGE_KEY"
    unset GH_TOKEN
elif [[ -z $expected ]]; then
    bash .github/scripts/restore-trunk-artifact.sh "nupp-compiler-v1-$family" "$dir" "$TRUNK_COMMITS"
    unset GH_TOKEN
fi
[[ $(sh scripts/stage0-runtime --host) == "$target" ]] || exit 1
[[ -s $dir/core-cli.tar && -s $dir/compiler-key ]] || exit 1
receipt=$(cat "$dir/compiler-key")
# Only the probe selects a trunk build. During an image rollout the
# next runner can verify the selected generation on a newer image.
[[ $receipt == "$family"* ]] || exit 1
revision=${receipt#"$family"}
if [[ ${3:-} == pr || ( -n $expected && $revision == *-stage-0 ) ]]; then
    [[ ${GITHUB_EVENT_NAME:-} == merge_group && ${CORE_INPUTS:-} =~ ^[a-f0-9]{64}$ ]] || exit 1
    [[ $revision =~ ^[[:alnum:]._-]+-$CORE_INPUTS-stage-0$ ]] || exit 1
else
    [[ $revision =~ ^[[:alnum:]._-]+-[0-9a-f]{64}-stage-self$ ]] || exit 1
fi
if [[ -z $expected ]]; then
    [[ ${revision%-*-stage-*} == "$ImageVersion" ]] || exit 1
fi

staged=$(mktemp -d)
cleanup() {
    # A probe must leave the cold bootstrap untouched on a miss.
    if [[ $keep == false ]]; then
        if [[ ! -d $staged/core-cli && -d .nupp/core-cli ]]; then
            mv .nupp/core-cli "$staged/core-cli"
        fi
        if [[ -d $staged/previous ]]; then mv "$staged/previous" .nupp/core-cli; fi
    fi
    rm -rf "$staged"
}
keep=true
trap cleanup EXIT
tar -xf "$dir/core-cli.tar" -C "$staged"
generation=$(cat "$staged/core-cli/current")
[[ $generation =~ ^[0-9a-f]{64}$ && ${expected:-$generation} == "$generation" ]] || exit 1
pair="$staged/core-cli/$generation"
[[ $(cat "$pair/source") =~ ^[0-9a-f]{64}$ ]] || exit 1
[[ $(cat "$pair/builder") =~ ^core\ [0-9a-f]{64}$ ]] || exit 1
rm -f "$staged/core-cli/stamp" "$staged/core-cli/failed"
mkdir -p .nupp
keep=false
if [[ -d .nupp/core-cli ]]; then
    mv .nupp/core-cli "$staged/previous"
fi
mv "$staged/core-cli" .nupp/core-cli
sh scripts/core-cli current
NUPP_CORE_AUTO_REBUILD=0 ./bin/nupp version
[[ $(cat .nupp/core-cli/current) == "$generation" ]] || exit 1
if [[ -n $expected ]]; then keep=true; fi
echo "Verified Windows ARM64 compiler $generation against this checkout."
echo "generation=$generation" >> "$GITHUB_OUTPUT"
