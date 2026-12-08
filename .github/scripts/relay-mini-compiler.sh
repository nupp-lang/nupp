#!/usr/bin/env bash
# Only the protected default-branch workflow has the private repo deploy key.
set -euo pipefail
[[ $PR =~ ^[1-9][0-9]*$ && $RUN =~ ^[1-9][0-9]*$ && $ATTEMPT =~ ^[1-9][0-9]*$ ]]
[[ $MERGE =~ ^[0-9a-f]{40}$ && $PLATFORM =~ ^(linux|macos)$ ]]
repo=repos/nupp-lang/nupp
pr=$(gh api "$repo/pulls/$PR")
jq -e '.state=="open" and (.draft|not) and .user.id==190930 and .base.repo.id==1326067536 and (.head.repo.id==1326067536 or .head.repo.owner.id==190930)' <<< "$pr" >/dev/null
head=$(jq -r .head.sha <<< "$pr")
test "$(gh api "$repo/git/ref/pull/$PR/merge" --jq .object.sha)" = "$MERGE"
gh api "$repo/actions/runs/$RUN/attempts/$ATTEMPT" |
  jq -e --arg head "$head" --argjson pr "$PR" '
    .event=="pull_request" and .path==".github/workflows/compiler.yml" and
    (.status=="in_progress" or .status=="queued") and .head_sha==$head and any(.pull_requests[]; .number==$pr)' >/dev/null

# An active request job proves this platform is selected and its consumer is waiting.
gh api "$repo/actions/runs/$RUN/attempts/$ATTEMPT/jobs?per_page=100" |
  jq -e --arg job "mini/ci ($PLATFORM) / request" \
    'any(.jobs[]; .name==$job and .status=="in_progress")' >/dev/null

umask 077
dir=$(mktemp -d)
key="$dir/identity"
printf '%s\n' "$MINI_COMPILER_DISPATCH" > "$key"
unset MINI_COMPILER_DISPATCH
echo 'github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl' > "$dir/known_hosts"
export GIT_SSH_COMMAND="ssh -i $key -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile=$dir/known_hosts -o StrictHostKeyChecking=yes"
git init --bare -q "$dir/git"
cd "$dir/git"
git remote add origin git@github.com:mtdowling/nupp-runners.git
ticket="$PR/$RUN/$ATTEMPT/$MERGE/$PLATFORM"
request="refs/tags/build/$ticket"
receipt="refs/tags/receipt/$ticket"
git fetch -q --no-tags origin refs/heads/main
git push -q origin "FETCH_HEAD:$request"
cleanup() {
  git push -q origin ":$request" >/dev/null 2>&1 || true
  rm "$key"
}
trap cleanup EXIT
until git fetch -q --no-tags origin "$receipt" 2>/dev/null; do
  # A busy or offline mini relinquishes the build to the normal hosted runner.
  if (( SECONDS > 120 )); then
    if ! git ls-remote --exit-code origin "refs/tags/started/$ticket" >/dev/null; then
      echo "Mini did not claim the build; using hosted CI."
      exit 0
    fi
  fi
  sleep 5
done
message=$(git cat-file tag FETCH_HEAD | sed '1,/^$/d')
test "$(jq -r .result <<< "$message")" = success || exit 0
url=$(jq -er .url <<< "$message")
[[ $url == https://*.blob.core.windows.net/* || $url == https://*.actions.githubusercontent.com/* || $url == https://release-assets.githubusercontent.com/* ]]
echo "::add-mask::$url"
# The archive is PR output. Copy only the two expected regular files to a
# fixed directory. Nothing from the worker runs with the relay credential.
curl --fail --silent --show-error --proto '=https' "$url" -o "$dir/compiler.zip"
python3 - "$dir/compiler.zip" "$RUNNER_TEMP/mini-handoff" <<'PY'
import pathlib, shutil, sys, zipfile
out = pathlib.Path(sys.argv[2])
out.mkdir()
with zipfile.ZipFile(sys.argv[1]) as archive:
    if sorted(archive.namelist()) != ["compiler-key", "core-cli.tar"]:
        raise SystemExit("unexpected compiler archive members")
    for name, limit in [("compiler-key", 4096), ("core-cli.tar", 1024**3)]:
        info = archive.getinfo(name)
        if not 0 < info.file_size <= limit:
            raise SystemExit("unexpected compiler archive size")
        with archive.open(info) as source, (out / name).open("xb") as target:
            shutil.copyfileobj(source, target)
PY
private_run=$(jq -er .private_run <<< "$message")
[[ $private_run =~ ^[1-9][0-9]*$ ]]
{
  echo "head=$head"
  echo "private_run=$private_run"
  echo "ready=true"
} >> "$GITHUB_OUTPUT"
git push -q origin ":$receipt" ":refs/tags/started/$ticket" >/dev/null || true
