#!/usr/bin/env bash
# Reuse a successful merge-queue result for the exact commit under validation.
set -euo pipefail

artifact=$1
destination=$2
receipt=$3
key=$4
payload=${5:-$receipt}

case "${GITHUB_EVENT_NAME:-}:${GITHUB_REF:-}" in
    push:refs/heads/*)
        branch=${GITHUB_REF#refs/heads/}
        ;;
    merge_group:refs/heads/gh-readonly-queue/*/pr-*)
        branch=${GITHUB_REF#refs/heads/gh-readonly-queue/}
        branch=${branch%/pr-*}
        ;;
    *) exit 0 ;;
esac

repo="repos/$GITHUB_REPOSITORY"
candidates=$(gh api --method GET "$repo/actions/workflows/compiler.yml/runs" \
    -f head_sha="$GITHUB_SHA" -f event=merge_group -f status=success -F per_page=10 \
    --jq '.workflow_runs[] | [.id, .path, .event, .conclusion, .head_repository.full_name, .head_branch, .head_sha] | @tsv') || exit 0

staged=$(mktemp -d)
trap 'rm -rf "$staged"' EXIT
while IFS=$'\t' read -r run workflow event result repository ref revision; do
    [[ "$run" =~ ^[0-9]+$ && "$run" != "${GITHUB_RUN_ID:-}" ]] || continue
    [[ "$workflow" == .github/workflows/compiler.yml && "$event" == merge_group \
        && "$result" == success && "$repository" == "$GITHUB_REPOSITORY" \
        && "$ref" == "gh-readonly-queue/$branch/pr-"* && "$revision" == "$GITHUB_SHA" ]] || continue
    download="$staged/$run"
    if gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "$artifact" --dir "$download" \
        && [[ -s "$download/$payload" && "$(cat "$download/$receipt" 2>/dev/null)" == "$key" ]] \
        && mkdir -p "$destination" && mv "$download/$payload" "$destination/$payload"; then
        printf 'Restored %s from successful merge-queue run %s for %s.\n' "$artifact" "$run" "$GITHUB_SHA"
        break
    fi
done <<< "$candidates"
