#!/usr/bin/env bash
# Cancel compiler runs only after observing that their obsolete queue ref is gone.
set -euo pipefail

workflow=.github/workflows/compiler.yml
queue_branch='^gh-readonly-queue/(.+)/pr-[1-9][0-9]*-[0-9a-f]{40}$'
live_statuses=(queued in_progress pending waiting requested)

read_api() {
    local path=$1
    shift
    if ! gh api "$@" "$path"; then
        printf 'Could not read %s\n' "$path" >&2
        return 1
    fi
}

active_runs() {
    local repo=$1 branch=$2 filters=() status filter pages rows combined=()
    if [[ -n $branch ]]; then
        filters=("branch=$branch")
    else
        for status in "${live_statuses[@]}"; do
            filters+=("status=$status")
        done
    fi
    for filter in "${filters[@]}"; do
        pages=$(read_api "repos/$repo/actions/workflows/compiler.yml/runs" \
            --method GET --paginate --slurp -f event=merge_group -f "$filter" -F per_page=100) || return 1
        rows=$(jq -sce --arg repo "$repo" --arg workflow "$workflow" --arg branch "$branch" '
            if length == 1 then .[0] else error("expected one run listing") end |
            if type == "array" and length > 0 and all(.[];
                type == "object" and (.workflow_runs | type == "array") and all(.workflow_runs[]; type == "object"))
            then [.[].workflow_runs[] | select(
                (.id | type == "number") and .id > 0 and .id == (.id | floor) and
                .event == "merge_group" and .path == $workflow and
                (.status == "queued" or .status == "in_progress" or .status == "pending" or
                    .status == "waiting" or .status == "requested") and
                (.head_repository | type == "object") and .head_repository.full_name == $repo and
                ($branch == "" or .head_branch == $branch)
            )]
            else error("invalid workflow run page") end' <<< "$pages") || return 1
        combined+=("$rows")
    done
    printf '%s\n' "${combined[@]}" | jq -sc 'reduce .[][] as $run ({}; .[$run.id | tostring] = $run) | .[]'
}

missing_ref() {
    local repo=$1 branch=$2 path refs
    path=$(jq -nr --arg branch "$branch" '$branch | @uri | gsub("%2F"; "/")') || return 1
    refs=$(read_api "repos/$repo/git/matching-refs/heads/$path") || return 1
    jq -se --arg exact "refs/heads/$branch" '
        length == 1 and (.[0] | type == "array" and all(.[];
            type == "object" and (.ref | type == "string") and .ref != $exact))
    ' <<< "$refs" > /dev/null
}

verified_stale() {
    local repo=$1 branch=$2 head=$3 base comparison
    [[ $head =~ ^[0-9a-f]{40}$ && $branch =~ $queue_branch ]] || return 1
    base=$(jq -nr --arg base "${BASH_REMATCH[1]}" '$base | @uri') || return 1
    missing_ref "$repo" "$branch" || return 1

    # Landed candidates lose their refs too. Keep their validation runs.
    comparison=$(read_api "repos/$repo/compare/$head...$base?per_page=1") || return 1
    jq -se 'length == 1 and (.[0] | type == "object" and (.status == "behind" or .status == "diverged"))' \
        <<< "$comparison" > /dev/null || return 1

    # A replacement ref can appear while the target history is being read.
    missing_ref "$repo" "$branch"
}

prune() {
    local repo=$1 branch=$2 cancel=$3 runs run values run_id head_branch head
    if [[ -n $branch && ! $branch =~ $queue_branch ]]; then
        return 0
    fi
    runs=$(active_runs "$repo" "$branch") || return 0
    while IFS= read -r run; do
        [[ -n $run ]] || continue
        values=$(jq -er 'select((.head_branch | type) == "string" and (.head_sha | type) == "string") |
            [.id, .head_branch, .head_sha] | @tsv' <<< "$run") || continue
        IFS=$'\t' read -r run_id head_branch head <<< "$values"
        if verified_stale "$repo" "$head_branch" "$head"; then
            printf 'Superseded merge-queue run %s on %s\n' "$run_id" "$head_branch"
            if [[ $cancel == true ]]; then
                gh api -X POST "repos/$repo/actions/runs/$run_id/cancel" > /dev/null ||
                    printf 'Could not cancel %s\n' "$run_id" >&2
            fi
        fi
    done <<< "$runs"
}

main() {
    local branch= cancel=false
    while (( $# )); do
        case $1 in
            --branch)
                [[ $# -ge 2 ]] || { printf '%s\n' '--branch requires a value' >&2; return 2; }
                branch=$2
                shift 2
                ;;
            --cancel) cancel=true; shift ;;
            -h|--help)
                printf 'usage: %s [--branch BRANCH] [--cancel]\n' "$0"
                return
                ;;
            *) printf 'unknown option: %s\n' "$1" >&2; return 2 ;;
        esac
    done
    prune "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}" "$branch" "$cancel"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
