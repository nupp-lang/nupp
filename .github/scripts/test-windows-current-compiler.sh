#!/usr/bin/env bash
# Exercise the queue probe and the second runner with recorded inputs.
set -euo pipefail
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root"/{bin,scripts,.github/scripts,.nupp/core-cli}
cp .github/scripts/{restore-trunk-artifact,windows-current-compiler}.sh "$root/.github/scripts"
cd "$root"
driver=.github/scripts/windows-current-compiler.sh
export RUNNER_OS=Windows RUNNER_ARCH=ARM64 ImageOS=win11 ImageVersion=123
export NUPP_CORE_SECOND_STAGE='' GITHUB_REPOSITORY=example/repo DEFAULT_BRANCH=main
export TRUNK_COMMITS=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export CORE_PINS GITHUB_OUTPUT="$root/output"
CORE_PINS=$(printf '%064d' 1)
gen=$(printf '%064d' 2)
family=nupp-corecli-v4-Windows-ARM64-$CORE_PINS-aarch64-pc-windows-gnullvm-$ImageOS-
export family
echo old > .nupp/core-cli/current
echo 'echo aarch64-pc-windows-gnullvm' > scripts/stage0-runtime
cat > scripts/core-cli <<'STUB'
set -eu
cd .nupp/core-cli
test "$1" = current
test ! -e stamp
test ! -e failed
test "$(cat "$(cat current)/source")" = "$CORE_PINS"
STUB
cat > bin/nupp <<'STUB'
#!/bin/sh
set -eu
test "$1" = version
test "$NUPP_CORE_AUTO_REBUILD" = 0
test -z "${GH_TOKEN:-}"
test ! -e broken
STUB
chmod +x bin/nupp
gh() {
    if [[ $1 == api ]]; then
        if [[ $2 == */actions/runs/* ]]; then
            cat result
        else
            echo 10
        fi
    else
        [[ $1 == run && $2 == download && $3 == 10 && $7 == "nupp-compiler-v1-$family" ]] || return 1
        mkdir -p "${!#}"
        cp compiler-key core-cli.tar "${!#}/"
        [[ ! -e interrupted ]]
    fi
}
export -f gh
run() {
    rm -rf handoff output
    GH_TOKEN=probe bash "$driver" handoff
}
miss() {
    if run; then echo "Unexpected reuse on $1" >&2; exit 1; fi
    [[ ! -s output && $(cat .nupp/core-cli/current) == old ]] || exit 1
}
producer() {
    printf '.github/workflows/compiler.yml\t%s\tsuccess\t%s\tmain\t%s\n' "$1" "$GITHUB_REPOSITORY" "$2" > result
}
mkdir -p "core-cli/$gen"
touch core-cli/stamp core-cli/failed
echo "$gen" > core-cli/current
echo "core $gen" > "core-cli/$gen/builder"
echo "$family$ImageVersion-$gen-stage-self" > compiler-key
producer push "$TRUNK_COMMITS"
tar -cf core-cli.tar core-cli
miss unrecorded
echo "$gen" > "core-cli/$gen/source"
tar -cf core-cli.tar core-cli
miss stale
echo "$CORE_PINS" > "core-cli/$gen/source"
tar -cf core-cli.tar core-cli
producer pull_request "$TRUNK_COMMITS"
miss pull_request
producer push bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
miss unrelated
producer push "$TRUNK_COMMITS"
touch interrupted
miss interrupted
rm interrupted
ImageVersion=456 miss different_image
touch broken
miss smoke
rm broken
run
[[ $(cat output) == "generation=$gen" && $(cat .nupp/core-cli/current) == old ]] || exit 1
if bash "$driver" handoff "$CORE_PINS"; then exit 1; fi
ImageVersion=456 bash "$driver" handoff "$gen"
[[ $(cat .nupp/core-cli/current) == "$gen" ]] || exit 1

# Only an exact queue candidate with both verified PR artifacts can
# supply a stage-0 receipt. A trunk probe may never accept that receipt.
echo old > .nupp/core-cli/current
export CORE_INPUTS="$gen" WINDOWS_STAGE_KEY="nupp-windows-arm64-stage-one-v1-$CORE_PINS"
export GITHUB_EVENT_NAME=merge_group
echo "$family$ImageVersion-$CORE_INPUTS-stage-0" > compiler-key
miss unverified_pr
node() {
    [[ $1 == .github/scripts/restore-pr-compiler.mjs && $2 == "nupp-compiler-v1-$family" ]]
    [[ $4 == "$(cat compiler-key)" && $5 == "$WINDOWS_STAGE_KEY" ]]
    mkdir "$3"
    cp compiler-key core-cli.tar "$3/"
}
export -f node
GH_TOKEN=probe bash "$driver" verified "" pr
[[ $(cat output) == "generation=$gen" && $(cat .nupp/core-cli/current) == old ]]
if GITHUB_EVENT_NAME=push bash "$driver" verified "$gen"; then exit 1; fi
if CORE_INPUTS=$CORE_PINS bash "$driver" verified "$gen"; then exit 1; fi
if bash "$driver" verified "$CORE_PINS"; then exit 1; fi
ImageVersion=456 bash "$driver" verified "$gen"
[[ $(cat .nupp/core-cli/current) == "$gen" ]]
