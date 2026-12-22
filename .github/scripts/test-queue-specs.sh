#!/usr/bin/env bash
# Exercise the exact first-parent and workflow boundaries on a real Git history.
set -euo pipefail
driver="$(cd "$(dirname "$0")" && pwd)/queue-specs.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export fixture=$root GITHUB_REPOSITORY=example/nupp GITHUB_REF_NAME=main
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
git init -q "$root/tree"
cd "$root/tree"
git config user.name Test
git config user.email test@example.invalid
mkdir -p src specs/todo docs
commit() {
    echo update >> "$1"
    git add .
    git commit -qm "Update $1"
    git rev-parse HEAD
}
base=$(commit README.md)
code=$(commit src/change.nupp)
one=$(commit specs/todo/a.md)
two=$(commit specs/todo/b.md)
docs=$(commit docs/index.md)
more=$(commit src/change.nupp)
last=$(commit specs/todo/c.md)

gh() {
    [[ "$1" = api && "$*" = *"/actions/workflows/compiler.yml/runs"* ]] || return 1
    local arg revision
    for arg do
        if [[ $arg = head_sha=* ]]; then revision=${arg#*=}; fi
    done
    cat "$fixture/$revision"
}
export -f gh

receipt() {
    jq -n --arg sha "$1" --arg parent "$(git rev-parse "$1^")" --argjson id "$2" '
        {workflow_runs: [{id: $id, path: ".github/workflows/compiler.yml",
          event: "merge_group", conclusion: "success", head_repository: {full_name:"example/nupp"},
          head_sha: $sha, head_branch: ("gh-readonly-queue/main/pr-5-" + $parent)}]}' > "$fixture/$1"
}
for sha in "$one" "$two" "$docs" "$more" "$last"; do receipt "$sha" 12; done
receipt "$code" 11

expect() {
    local actual
    if actual=$(bash "$driver" "$1" "$2" "$3" 2>/dev/null); then
        [[ $4 != miss && $actual = "$4" ]]
    else
        [[ $4 = miss && -z $actual ]]
    fi
}
expect "$base" "$base" "$two" 11
expect "$base" "$base" "$one" 11
expect "$base" "$code" "$two" miss
expect "$code" "$code" "$two" miss
expect "$base" "$base" "$docs" miss
expect "$base" "$base" "$last" miss
expect "$base" "$base" "$code" miss
for sha in "$one" "$code" "$two"; do
    mv "$fixture/$sha" "$fixture/saved"
    expect "$base" "$base" "$two" miss
    for edit in '.id=null' '.path="other"' '.event="push"' '.conclusion="failure"' \
            '.head_repository.full_name="other/nupp"' '.head_sha="other"' \
            '.head_branch |= sub("main";"other")' '.head_branch += "wrong"'; do
        jq ".workflow_runs[0] |= ($edit)" "$fixture/saved" > "$fixture/$sha"
        expect "$base" "$base" "$two" miss
    done
    mv "$fixture/saved" "$fixture/$sha"
done

mkdir -p .github/workflows .github/scripts scripts
workflow=$(commit .github/workflows/compiler.yml)
validator=$(commit scripts/validate-local)
fixtureTest=$(commit .github/scripts/test-validate-local.mjs)
unrelated=$(commit scripts/validate-local-backup)
receipt "$workflow" 21
receipt "$validator" 22
receipt "$fixtureTest" 23
receipt "$unrelated" 24
expect "$last" "$last" "$fixtureTest" 21
expect "$last" "$last" "$unrelated" miss
expect "$last" "$workflow" "$fixtureTest" miss
expect "$workflow" "$workflow" "$fixtureTest" miss
mv "$fixture/$validator" "$fixture/saved"
expect "$last" "$last" "$fixtureTest" miss

# A single suite-only squash then a spec-only squash landed together
# in #1021 and #1023. Nothing after the suites changes their inputs.
mkdir -p tests/front
echo initial > tests/secondtest.nupp
added=$(commit tests/front/sampletest.lua)
echo update >> tests/secondtest.nupp
edited=$(commit tests/front/sampletest.lua)
design=$(commit specs/todo/next.md)
receipt "$added" 31
receipt "$edited" 32
receipt "$design" 33
expect "$added" "$added" "$design" 32
expect "$unrelated" "$unrelated" "$design" miss
mv "$fixture/$edited" "$fixture/suite"
expect "$added" "$added" "$design" miss
mv "$fixture/suite" "$fixture/$edited"
follow=$(commit scripts/validate-local)
receipt "$follow" 34
expect "$added" "$added" "$follow" miss
echo update >> tests/front/sampletest.lua
helper=$(commit tests/front/support.lua)
spec=$(commit specs/todo/other.md)
receipt "$helper" 35
receipt "$spec" 36
expect "$follow" "$follow" "$spec" miss

modified=$(commit tests/front/sampletest.lua)
new=$(commit tests/front/newtest.nupp)
prose=$(commit specs/todo/more.md)
receipt "$modified" 37
receipt "$new" 38
receipt "$prose" 39
expect "$modified" "$modified" "$prose" miss
git checkout -q --detach "$unrelated"

# Replay the workflow's actual push lookup. A validator-only revert
# leaves a docs-only push, which the validator's receipt cannot cover.
awk '/^        id: queue-run$/ { step=1 }
    step && /^        run: \|$/ { body=1; next }
    body && /^        [^ ]|^      [^ ]/ { exit }
    body { sub(/^          /, ""); print }' \
    "$(dirname "$driver")/../workflows/compiler.yml" > "$root/lookup"
echo update >> scripts/validate-local
mixed=$(commit docs/index.md)
git restore --source="$unrelated" scripts/validate-local
git commit -qam 'Revert driver'
cp "$driver" .github/scripts/
cp "$(dirname "$driver")/classify-changes.lua" .github/scripts/
HEAD_SHA=$(git rev-parse HEAD)
export HEAD_SHA GREEN_BASE=$unrelated PUSH_BEFORE=$unrelated
export GITHUB_OUTPUT=$root/out GITHUB_STEP_SUMMARY=$root/summary
git diff --name-only "$GREEN_BASE" "$HEAD_SHA" > changed-paths.txt
gh() {
    # Only the tip has a successful run.
    [[ "$*" = *"--jq "* && "$*" = *"head_sha=$HEAD_SHA "* ]] || return 1
    echo "25 https://example.invalid/25"
}
export -f gh
lookup() {
    : > "$GITHUB_OUTPUT"
    bash -e "$root/lookup"
    [[ "$(grep '^id=' "$GITHUB_OUTPUT" || :)" = "$1" ]]
}
if command -v luajit >/dev/null; then
    lookup ''
    git diff --name-only "$mixed" "$HEAD_SHA" > changed-paths.txt
    GREEN_BASE=$mixed PUSH_BEFORE=$mixed lookup id=25
fi
luajit() { return 1; }
export -f luajit
lookup ''
unset -f luajit
git() {
    if [[ $1 = diff ]]; then return 128; fi
    command git "$@"
}
export -f git
lookup ''
