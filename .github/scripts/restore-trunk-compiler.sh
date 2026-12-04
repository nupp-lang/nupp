#!/usr/bin/env bash
# Recover a compiler candidate only from a successful push workflow on trunk.
# The launcher still checks it against the checkout and rebuilds if necessary.
set -euo pipefail

repo="repos/$GITHUB_REPOSITORY"
candidates=$(gh api --method GET "$repo/actions/artifacts" \
    -f name="$COMPILER_ARTIFACT" -F per_page=30 \
    --jq '.artifacts[] | select(.expired == false) | .workflow_run.id') || exit 0
for candidate in $candidates; do
    # A worktree or PR may publish an archive with the same name.
    found=$(gh api "$repo/actions/runs/$candidate" \
        --jq '[.path, .event, .conclusion, .head_branch, .head_repository.full_name] | @tsv') || continue
    trusted=$(printf '.github/workflows/compiler.yml\tpush\tsuccess\t%s\t%s' "$DEFAULT_BRANCH" "$GITHUB_REPOSITORY")
    if [ "$found" != "$trusted" ]; then
        continue
    fi
    if gh run download "$candidate" --repo "$GITHUB_REPOSITORY" --name "$COMPILER_ARTIFACT" \
        --dir "$RUNNER_TEMP/nupp-compiler-handoff"; then
        echo "Recovered a compiler from trunk run $candidate."
        break
    fi
done
