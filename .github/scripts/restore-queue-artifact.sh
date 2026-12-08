#!/usr/bin/env bash
# Reuse a successful merge-queue result. Compilers require the exact commit;
# fixpoint receipts can also come from the same queue with identical proof inputs.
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

restore() {
    local run=$1 download="$staged/$1"
    gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "$artifact" --dir "$download" \
        && [[ -s "$download/$payload" && "$(cat "$download/$receipt" 2>/dev/null)" == "$key" ]] \
        && mkdir -p "$destination" && mv "$download/$payload" "$destination/$payload"
}

while IFS=$'\t' read -r run workflow event result repository ref revision; do
    [[ "$run" =~ ^[0-9]+$ && "$run" != "${GITHUB_RUN_ID:-}" ]] || continue
    [[ "$workflow" == .github/workflows/compiler.yml && "$event" == merge_group \
        && "$result" == success && "$repository" == "$GITHUB_REPOSITORY" \
        && "$ref" == "gh-readonly-queue/$branch/pr-"* && "$revision" == "$GITHUB_SHA" ]] || continue
    if restore "$run"; then
        printf 'Restored %s from successful merge-queue run %s for %s.\n' "$artifact" "$run" "$GITHUB_SHA"
        exit 0
    fi
done <<< "$candidates"

# The queue can test the same proof inputs in distinct speculative candidates.
# Recompute a producer's proof key from its Git objects before admitting its
# receipt. Never use this path to restore a compiler archive.
[[ "$receipt" == ci-fixpoint-receipt && "$payload" == "$receipt" && "$artifact" == "$key" \
    && "$key" =~ ^nupp-fixpoint-v1-[0-9a-f]{64}$ && "$GITHUB_EVENT_NAME" == merge_group \
    && "$GITHUB_REF" =~ ^refs/heads/gh-readonly-queue/.+/pr-[0-9]+-[0-9a-f]{40}$ ]] || exit 0
prefix="gh-readonly-queue/$branch/pr-"
previous=$(gh api --method GET "$repo/actions/artifacts" -f name="$artifact" -F per_page=10 \
    --jq '.artifacts[] | select(.expired == false and .size_in_bytes <= 4096) | .workflow_run | [.id, .head_branch, .head_sha] | @tsv') || exit 0
while IFS=$'\t' read -r run ref revision; do
    [[ "$run" =~ ^[0-9]+$ && "$run" != "${GITHUB_RUN_ID:-}" && "$ref" == "$prefix"* \
        && "${ref#"$prefix"}" =~ ^[1-9][0-9]*-[0-9a-f]{40}$ && "$revision" =~ ^[0-9a-f]{40}$ \
        && "$revision" != "$GITHUB_SHA" ]] || continue
    origin=$(gh api "$repo/actions/runs/$run" \
        --jq '[.path, .event, .conclusion, .head_repository.full_name, .head_branch, .head_sha] | @tsv') || continue
    expected=$(printf '.github/workflows/compiler.yml\tmerge_group\tsuccess\t%s\t%s\t%s' \
        "$GITHUB_REPOSITORY" "$ref" "$revision")
    [[ "$origin" == "$expected" ]] || continue
    if ! git cat-file -e "$revision^{commit}" 2>/dev/null; then
        git -c protocol.version=2 fetch --no-tags --no-write-fetch-head --depth=1 --filter=blob:none \
            origin "$revision" || continue
    fi
    prior_key=$(bash .github/scripts/fixpoint-key.sh "$revision") || continue
    if [[ "$prior_key" == "$key" ]] && restore "$run"; then
        printf 'Restored %s from successful merge-queue run %s with identical proof inputs.\n' "$artifact" "$run"
        break
    fi
done <<< "$previous"
