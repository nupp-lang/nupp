#!/usr/bin/env bash
# Recover a CI artifact only from a successful push workflow on a trunk.
set -euo pipefail

artifact=$1
destination=$2
repo="repos/$GITHUB_REPOSITORY"
candidates=$(gh api --method GET "$repo/actions/artifacts" \
    -f name="$artifact" -F per_page=30 \
    --jq '.artifacts[] | select(.expired == false) | .workflow_run.id') || exit 0
for candidate in $candidates; do
    # A worktree or PR may publish an archive with the same name.
    found=$(gh api "$repo/actions/runs/$candidate" \
        --jq '[.path, .event, .conclusion, .head_repository.full_name, .head_branch] | @tsv') || continue
    trusted=$(printf '.github/workflows/compiler.yml\tpush\tsuccess\t%s\t' "$GITHUB_REPOSITORY")
    case "$found" in
        "$trusted"main | "$trusted"core-dev | "$trusted$DEFAULT_BRANCH") ;;
        *) continue ;;
    esac
    if gh run download "$candidate" --repo "$GITHUB_REPOSITORY" --name "$artifact" --dir "$destination"; then
        echo "Restored $artifact from trunk run $candidate."
        break
    fi
done
