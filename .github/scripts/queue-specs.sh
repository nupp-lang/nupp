#!/usr/bin/env bash
# A queue can push a tested change followed by spec or validator squashes.
# Return the run that exercised the code only if the push started on the
# last green trunk and every commit has its own matching queue result.
set -euo pipefail
base=$1 before=$2 head=$3
[[ $base =~ ^[0-9a-f]{40}$ && $before == "$base" && $head =~ ^[0-9a-f]{40}$ ]] || exit 1
history=$(git rev-list --first-parent --parents --reverse --max-count=5 "$base..$head")
parent=$base
count=0
suites=false
while read -r sha previous extra; do
    count=$((count+1))
    [[ $count -le 4 && $previous == "$parent" && -z $extra ]] || exit 1
    if [[ $count == 1 ]]; then
        # Both the compiler sources and its workflow select full lanes.
        sources=$(git diff --name-only --no-renames "$parent" "$sha" -- \
            ':(glob)src/**/*.nupp' .github/workflows/compiler.yml)
        if [[ -z $sources ]]; then
            # The first run can also be focused on existing suites. Only
            # spec prose can follow it, so the suite selection is unchanged.
            changes=$(git diff --name-status --no-renames "$parent" "$sha")
            while IFS= read -r change; do
                [[ $change =~ ^M$'\t'tests/(.*/)?[[:alnum:]_]+test\.(lua|nupp)$ ]] || exit 1
            done <<< "$changes"
            suites=true
        fi
    else
        paths=$(git diff --name-only --no-renames "$parent" "$sha")
        while IFS= read -r path; do
            case "$path" in
                specs/*.md) ;;
                scripts/validate-local|.github/scripts/test-validate-local.mjs) [[ $suites == false ]] || exit 1 ;;
                *) exit 1 ;;
            esac
        done <<< "$paths"
    fi
    run=$(gh api --method GET "repos/$GITHUB_REPOSITORY/actions/workflows/compiler.yml/runs" \
        -f event=merge_group -f head_sha="$sha" -f status=success -F per_page=5 |
        jq -er --arg sha "$sha" --arg repo "$GITHUB_REPOSITORY" \
            --arg prefix "gh-readonly-queue/$GITHUB_REF_NAME/pr-" --arg parent "$parent" '
            first(.workflow_runs[] | select(
                .path == ".github/workflows/compiler.yml" and .event == "merge_group" and
                .head_repository.full_name == $repo and .head_sha == $sha and .conclusion == "success" and
                (.head_branch | startswith($prefix) and (ltrimstr($prefix) | test("^[0-9]+-" + $parent + "$")))
            ) | .id)')
    [[ $run =~ ^[1-9][0-9]*$ ]] || exit 1
    if [[ $count == 1 ]]; then producer=$run; fi
    parent=$sha
done <<< "$history"
[[ $count -ge 2 && $parent == "$head" ]] || exit 1
echo "$producer"
