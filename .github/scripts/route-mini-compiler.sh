#!/usr/bin/env bash
# A hosted worker can restore an exact compiler faster than a cross-repo handoff.
set -eu

# An exact cache still needs a hosted ARM runner. Let the mini take it
# when other matrix work has already waited longer than the handoff costs.
hosted_backlog() {
  local label=$1 runs run jobs
  runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/compiler.yml/runs?per_page=30" \
    --jq '[.workflow_runs[] | select(.status=="in_progress" or .status=="queued") | .id][:5][]') || return 1
  for run in $runs; do
    [ "$run" != "$GITHUB_RUN_ID" ] || continue
    jobs=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run/jobs?per_page=100") || continue
    if jq -e --arg label "$label" 'any(.jobs[];
        .status == "queued" and (.labels | index($label)) != null and
        (now - (.created_at | fromdateiso8601)) >= 120)' <<< "$jobs" > /dev/null; then
      return 0
    fi
  done
  return 1
}
for platform in linux macos; do
  case "$platform" in
    linux) selected=$LINUX; os=Linux; image=ubuntu24-arm64; label=ubuntu-24.04-arm ;;
    macos) selected=$MACOS; os=macOS; image=macos15; label=macos-15 ;;
  esac
  [ "$selected" = true ] || continue
  # A maintainer can exercise the handoff itself on an eligible PR.
  if [ "${USE_MINI:-false}" = true ]; then
    echo "$platform=true" >> "$GITHUB_OUTPUT"
    continue
  fi
  offload=true
  for ref in "$GITHUB_REF" "refs/heads/$BASE_REF"; do
    if ! caches=$(gh api --method GET "repos/$GITHUB_REPOSITORY/actions/caches" \
        -f ref="$ref" -f key="nupp-corecli-v3-$os-ARM64-$PINS-" -F per_page=100 \
        --jq '.actions_caches[].key'); then
      offload=false
      break
    fi
    if [[ "$INPUTS" != "" ]] && grep -Eq -- "-$image-[^-]+-$INPUTS$" <<< "$caches"; then
      if hosted_backlog "$label"; then
        echo "$platform hosted runners have queued work; using the mini."
      else
        echo "$platform has an exact hosted compiler cache."
        offload=false
      fi
      break
    fi
  done
  echo "$platform=$offload" >> "$GITHUB_OUTPUT"
done
