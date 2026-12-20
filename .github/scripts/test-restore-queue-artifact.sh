#!/usr/bin/env bash
# Exercise the restore command with a local Git history and recorded API rows.
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"
driver="$scripts/restore-queue-artifact.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

export fixture="$root/fixture" GITHUB_REPOSITORY=example/nupp GITHUB_RUN_ID=99
export GITHUB_SHA=7777777777777777777777777777777777777777
export ImageOS=ubuntu24 ImageVersion=test RUNNER_ARCH=ARM64 NUPP_VM_AUTO_LINK=0 MODE=normal
export GITHUB_REF=refs/heads/core-dev GITHUB_EVENT_NAME=push
mkdir -p "$fixture" "$root/repo"
cd "$root/repo"

queue_ref=gh-readonly-queue/core-dev/pr-8-base
prior_ref=gh-readonly-queue/core-dev/pr-8-8888888888888888888888888888888888888888
current_ref=refs/heads/gh-readonly-queue/core-dev/pr-8-9999999999999999999999999999999999999999
proof=ci-fixpoint-receipt
run=(50 .github/workflows/compiler.yml merge_group success "$GITHUB_REPOSITORY" "$queue_ref" "$GITHUB_SHA")

gh() {
  local path target id
  if [[ $1 == api ]]; then
    [[ $MODE != api-failure ]] || return 1
    for path in "$@"; do
      case "$path" in
        */actions/workflows/compiler.yml/runs) cat "$fixture/runs"; return ;;
        */actions/artifacts) cat "$fixture/previous"; return ;;
        */actions/runs/*) cat "$fixture/producer"; return ;;
      esac
    done
    return 1
  fi
  [[ $1 == run && $2 == download ]] || return 1
  id=$3
  printf '%s\n' "$id" >> "$fixture/downloaded"
  [[ -d $fixture/downloads/$id ]] || return 1
  target=${!#}
  mkdir "$target"
  cp -R "$fixture/downloads/$id/." "$target"
}
export -f gh

row() {
  local IFS=$'\t'
  printf '%s\n' "$*"
}

write_file() {
  local location="$fixture/downloads/$1"
  mkdir -p "$location"
  printf '%s' "$3" > "$location/$2"
}

restore() {
  rm -rf "$root/restored"
  : > "$fixture/downloaded"
  bash "$driver" "$1" "$root/restored" "$2" "$3" "$4" > "$fixture/stdout"
}

check_result() {
  local payload=$1 value=$2 downloads=$3
  diff -u <(printf '%s' "$downloads") "$fixture/downloaded"
  if [[ -n $value ]]; then
    diff -u <(printf '%s' "$value") "$root/restored/$payload"
  else
    [[ ! -e $root/restored/$payload ]]
  fi
}

bad_fields=(.github/workflows/another.yml push failure fork/nupp gh-readonly-queue/main/pr-8-base 8888888888888888888888888888888888888888)
: > "$fixture/runs"
for field in 1 2 3 4 5 6; do
  candidate=("${run[@]}")
  candidate[0]=$field
  candidate[field]=${bad_fields[field - 1]}
  row "${candidate[@]}" >> "$fixture/runs"
done
row 99 "${run[@]:1}" >> "$fixture/runs"
row "${run[@]}" >> "$fixture/runs"
key=compiler-for-this-stage
write_file 50 compiler-key "$key"$'\n'
write_file 50 core-cli.tar bundle
restore nupp-archive compiler-key "$key" core-cli.tar
check_result core-cli.tar bundle $'50\n'
[[ $(< "$fixture/stdout") == *'successful merge-queue run 50'* ]]

row "${run[@]}" > "$fixture/runs"
row 51 "${run[@]:1}" >> "$fixture/runs"
row 52 "${run[@]:1}" >> "$fixture/runs"
write_file 50 compiler-key $'another-stage\n'
write_file 51 compiler-key "$key"$'\n'
write_file 52 compiler-key "$key"$'\n'
write_file 52 core-cli.tar bundle
restore nupp-archive compiler-key "$key" core-cli.tar
check_result core-cli.tar bundle $'50\n51\n52\n'

row "${run[@]}" > "$fixture/runs"
write_file 50 "$proof" $'proof-key\n'
GITHUB_REF="refs/heads/$queue_ref" GITHUB_EVENT_NAME=merge_group restore proof "$proof" proof-key "$proof"
check_result "$proof" $'proof-key\n' $'50\n'

MODE=api-failure restore nupp-archive compiler-key "$key" core-cli.tar
check_result core-cli.tar '' ''
[[ ! -s $fixture/stdout ]]
rm -r "$fixture/downloads/50"
restore nupp-archive compiler-key "$key" core-cli.tar
check_result core-cli.tar '' $'50\n'
[[ ! -s $fixture/stdout ]]
GITHUB_EVENT_NAME=schedule restore nupp-archive compiler-key "$key" core-cli.tar
check_result core-cli.tar '' ''
[[ ! -s $fixture/stdout ]]

commit_fixture() {
  git add .
  git -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm 'Test fixture'
}

git init -q
mkdir -p .github/scripts .github/workflows
cp "$scripts/fixpoint-key.sh" .github/scripts/
printf '%s\n' 'env:' '  SETTING: test' 'jobs:' '  fixpoint:' '    run: proof' > .github/workflows/compiler.yml
commit_fixture
revision=$(git rev-parse HEAD)
printf '%s\n' 'Unrelated candidate change' > README.md
commit_fixture
: > "$fixture/runs"

previous_candidate() {
  local ref=$1 repository=$2 result=$3
  local proof_key
  proof_key=$(bash .github/scripts/fixpoint-key.sh)
  row 51 "$ref" "$revision" > "$fixture/previous"
  row "${run[@]:1:3}" "$repository" "$ref" "$revision" > "$fixture/producer"
  write_file 51 "$proof" "$proof_key"$'\n'
  GITHUB_REF="$current_ref" GITHUB_EVENT_NAME=merge_group restore "$proof_key" "$proof" "$proof_key" "$proof"
  if [[ $result == preserved ]]; then
    [[ $proof_key =~ ^nupp-fixpoint-v1-[0-9a-f]{64}$ ]]
    check_result "$proof" "$proof_key"$'\n' $'51\n'
    [[ $(< "$fixture/stdout") == *'identical proof inputs'* ]]
  else
    check_result "$proof" '' ''
    [[ ! -s $fixture/stdout ]]
  fi
}

previous_candidate "$prior_ref" "$GITHUB_REPOSITORY" preserved
previous_candidate "${prior_ref/pr-8-/pr-9-}" "$GITHUB_REPOSITORY" preserved
previous_candidate "${prior_ref/\/core-dev\//\/main\/}" "$GITHUB_REPOSITORY" rejected
previous_candidate "$prior_ref" fork/nupp rejected
printf '%s\n' 'env:' '  SETTING: test' 'jobs:' '  fixpoint:' '    run: new-proof' > .github/workflows/compiler.yml
commit_fixture
previous_candidate "$prior_ref" "$GITHUB_REPOSITORY" rejected
