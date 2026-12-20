#!/usr/bin/env bash
set -euo pipefail
driver="$(dirname "$0")/prune-merge-queue-runs.sh"
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT

export GITHUB_REPOSITORY=owner/project fixture
branch=gh-readonly-queue/core-dev/pr-269-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
head=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
run=$(jq -nc --arg repo "$GITHUB_REPOSITORY" --arg branch "$branch" --arg head "$head" '{
  id: 7, event: "merge_group", path: ".github/workflows/compiler.yml",
  status: "in_progress", head_repository: {full_name: $repo}, head_branch: $branch, head_sha: $head
}')
listing="[{\"workflow_runs\":[$run]}]"
ref="repos/$GITHUB_REPOSITORY/git/matching-refs/heads/$branch"
compare="repos/$GITHUB_REPOSITORY/compare/$head...core-dev?per_page=1"
cancel="-X POST repos/$GITHUB_REPOSITORY/actions/runs/7/cancel"
list="--method GET --paginate --slurp -f event=merge_group -f"
list_path="-F per_page=100 repos/$GITHUB_REPOSITORY/actions/workflows/compiler.yml/runs"
list_branch="$list branch=$branch $list_path"
exact="[{\"ref\":\"refs/heads/$branch\",\"object\":{\"sha\":\"$head\"}}]"

gh() {
  [[ $1 == api ]] || return 1
  shift
  printf '%s\n' "$*" >> "$fixture/actual"
  local index response
  index=$(wc -l < "$fixture/actual")
  response=$(sed -n "${index}p" "$fixture/responses")
  if [[ -z $response || $response == api-failure ]]; then
    return 1
  fi
  printf '%s\n' "$response"
}
export -f gh

check() {
  local name=$1 responses=$2 target=$3
  shift 3
  printf '%s\n' "$responses" > "$fixture/responses"
  : > "$fixture/actual"
  : > "$fixture/expected"
  if (( $# )); then
    printf '%s\n' "$@" > "$fixture/expected"
  fi
  if [[ $name == dry-run ]]; then
    bash "$driver" --branch "$target" > "$fixture/stdout" 2> "$fixture/stderr"
    [[ $(< "$fixture/stdout") == 'Superseded merge-queue run 7 on '* ]]
  else
    bash "$driver" --branch "$target" --cancel > "$fixture/stdout" 2> "$fixture/stderr"
  fi
  diff -u "$fixture/expected" "$fixture/actual" || { printf 'Failed case %s\n' "$name" >&2; return 1; }
}

check stale "$listing"$'\n'"[{\"ref\":\"refs/heads/$branch-different\"}]"$'\n{"status":"diverged"}\n[]\n{}' \
  "$branch" "$list_branch" "$ref" "$compare" "$ref" "$cancel"
check live "$listing"$'\n'"$exact" "$branch" "$list_branch" "$ref"
check recreated "$listing"$'\n[]\n{"status":"behind"}\n'"$exact" \
  "$branch" "$list_branch" "$ref" "$compare" "$ref"
for state in ahead identical; do
  check "$state" "$listing"$'\n[]\n'"{\"status\":\"$state\"}" "$branch" "$list_branch" "$ref" "$compare"
done
check missing-ref-read "$listing"$'\napi-failure' "$branch" "$list_branch" "$ref"
check incomplete-ref "$listing"$'\n[{}]' "$branch" "$list_branch" "$ref"
check missing-compare "$listing"$'\n[]\napi-failure' "$branch" "$list_branch" "$ref" "$compare"
check incomplete-compare "$listing"$'\n[]\n{}' "$branch" "$list_branch" "$ref" "$compare"
check missing-second-ref "$listing"$'\n[]\n{"status":"behind"}\napi-failure' \
  "$branch" "$list_branch" "$ref" "$compare" "$ref"
check unrelated-branch '' task/keep-running
check dry-run "$listing"$'\n[]\n{"status":"behind"}\n[]' "$branch" "$list_branch" "$ref" "$compare" "$ref"

rejected=$(jq -nc --argjson run "$run" '[{workflow_runs: [
  ($run | .status = "completed"), ($run | .event = "push"), ($run | .event = "schedule"),
  ($run | .event = "workflow_dispatch"), ($run | .path = "other.yml"),
  ($run | .head_repository.full_name = "fork/project"), ($run | .head_branch |= sub("269"; "270")),
  ($run | .id = -1), ($run | .head_sha = "invalid")
]}]')
check filters "$rejected" "$branch" "$list_branch"

statuses=()
responses=
for status in queued in_progress pending waiting requested; do
  statuses+=("$list status=$status $list_path")
  responses+="$listing"$'\n'
done
check sweep "$responses"$'[]\n{"status":"behind"}\n[]\n{}' '' \
  "${statuses[@]}" "$ref" "$compare" "$ref" "$cancel"
check listing-failure "$listing"$'\napi-failure' '' "${statuses[0]}" "${statuses[1]}"
for page in null '{}' '{"workflow_runs":{}}' '{"workflow_runs":[null]}'; do
  check malformed-page "[{\"workflow_runs\":[$run]},$page]" "$branch" "$list_branch"
done
check two-documents "$listing []" "$branch" "$list_branch"
