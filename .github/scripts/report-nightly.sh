#!/usr/bin/env bash
# Keep one open issue that lists the jobs the last nightly run failed, and
# close it when a run passes. RESULT is the run's own conclusion.
set -euo pipefail

title='Nightly failures'
run_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
issue=$(gh issue list --repo "$GITHUB_REPOSITORY" --state open --app github-actions --limit 100 \
    --json number,title --jq "[.[] | select(.title == \"$title\")][0].number // empty")

if [[ "$RESULT" == success ]]; then
    if [[ -n "$issue" ]]; then
        gh issue close "$issue" --repo "$GITHUB_REPOSITORY" --comment "[This run]($run_url) of \`$GITHUB_SHA\` passed."
    fi
    exit 0
fi

failed=$(gh api --paginate \
    "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT/jobs?per_page=100" \
    --jq '.jobs[] | select(.conclusion == "failure" or .conclusion == "timed_out" or .conclusion == "cancelled")
        | "- [\(.name)](\(.html_url)): \(.conclusion)"' | LC_ALL=C sort)
body=$(printf '[The last nightly run](%s) of `%s` failed these jobs:\n\n%s\n' \
    "$run_url" "$GITHUB_SHA" "${failed:-- none was reported; see the run}")

if [[ -n "$issue" ]]; then
    gh issue edit "$issue" --repo "$GITHUB_REPOSITORY" --body "$body"
else
    gh issue create --repo "$GITHUB_REPOSITORY" --title "$title" --body "$body"
fi
