#!/bin/sh
# A build must not publish over a newer one. The head of main may always
# publish. A build that main has moved past publishes only when it is ahead of
# the revision the site shows, so a busy main still gets its pages out.
set -eu
current=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq .object.sha)
if [ "$current" = "$GITHUB_SHA" ]; then
    printf 'deploy=true\n' >> "$GITHUB_OUTPUT"
    exit 0
fi
shown=$(gh api "repos/$GITHUB_REPOSITORY/deployments?environment=github-pages&per_page=1" --jq '.[0].sha // ""')
if [ -z "$shown" ]; then
    printf 'deploy=true\n' >> "$GITHUB_OUTPUT"
    exit 0
fi
order=$(gh api "repos/$GITHUB_REPOSITORY/compare/$shown...$GITHUB_SHA" --jq .status)
if [ "$order" = ahead ]; then
    printf 'deploy=true\n' >> "$GITHUB_OUTPUT"
else
    printf 'deploy=false\n' >> "$GITHUB_OUTPUT"
    echo 'The site already shows this revision or a newer one; skip this deployment.'
fi
