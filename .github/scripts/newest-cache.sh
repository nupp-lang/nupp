#!/usr/bin/env bash
# Print the key of the newest cache entry this run can restore under the first
# PREFIX that has one, or nothing.
#
#   newest-cache.sh PREFIX...
#
# A restore key is searched in the run's own ref before its base branch, so a
# task branch's own entry from hours ago shadows the trunk's entry from
# minutes ago, and a branch that has just merged the trunk rebuilds what the
# trunk already built. Asked of both scopes, the newer wins. The entries are
# content-validated, so the choice can cost time but cannot change an answer.
#
# Reads GITHUB_REPOSITORY, GITHUB_REF and BASE_REF (the base branch name).
set -uo pipefail

repo="repos/$GITHUB_REPOSITORY/actions/caches"
refs=("$GITHUB_REF")
if [ -n "${BASE_REF:-}" ] && [ "refs/heads/$BASE_REF" != "$GITHUB_REF" ]; then
    refs+=("refs/heads/$BASE_REF")
fi

for prefix in "$@"; do
    [ -n "$prefix" ] || continue
    newest=
    newest_at=
    for ref in "${refs[@]}"; do
        found=$(gh api --method GET "$repo" -f key="$prefix" -f ref="$ref" \
            -f sort=created_at -f direction=desc -F per_page=1 \
            --jq '.actions_caches[0] | select(. != null) | [.created_at, .key] | @tsv' 2>/dev/null) || continue
        [ -n "$found" ] || continue
        at=${found%%$'\t'*}
        if [ -z "$newest_at" ] || [[ "$at" > "$newest_at" ]]; then
            newest_at=$at
            newest=${found#*$'\t'}
        fi
    done
    if [ -n "$newest" ]; then
        printf '%s\n' "$newest"
        exit 0
    fi
done
