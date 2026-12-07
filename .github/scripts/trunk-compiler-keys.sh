#!/usr/bin/env bash
# Print the cache keys of compilers the default branch built from this
# commit's ancestors, nearest ancestor first, at most three.
#
#   trunk-compiler-keys.sh FAMILY
#
# A trunk build saves a marker beside its compiler,
# `nupp-corecli-at-v1-FAMILY<commit>-<rest of the compiler's key>`
# (`.github/actions/prepare`), so one listing of the markers answers which
# ancestors have a compiler and what each one's key is. A compiler built from
# an ancestor is older than these sources, which is what a trunk build starts
# from too; a newer one may expect library calls these sources lack.
#
# Reads GITHUB_REPOSITORY, DEFAULT_BRANCH and TRUNK_COMMITS (the ancestors,
# nearest first, separated by spaces). MARKERS, when set, names a file of
# marker keys to read instead of asking the API, for the test.
set -uo pipefail

family=$1
marker="nupp-corecli-at-v1-$family"

if [ -n "${MARKERS:-}" ]; then
    listed=$(cat "$MARKERS")
else
    listed=$(gh api --method GET "repos/$GITHUB_REPOSITORY/actions/caches" \
        -f key="$marker" -f ref="refs/heads/$DEFAULT_BRANCH" \
        -f sort=created_at -f direction=desc -F per_page=100 \
        --jq '.actions_caches[].key' 2>/dev/null) || exit 0
fi

# Plain lists rather than associative arrays: macOS still ships bash 3.2.
printed=" "
count=0
for commit in ${TRUNK_COMMITS:-}; do
    # The newest marker for a commit is listed first.
    found=$(printf '%s\n' "$listed" | grep -m 1 -F "$marker$commit-") || continue
    key="$family${found#"$marker$commit-"}"
    case "$printed" in
        *" $key "*) continue ;;
    esac
    printf '%s\n' "$key"
    printed="$printed$key "
    count=$((count + 1))
    [ "$count" -lt 3 ] || break
done
