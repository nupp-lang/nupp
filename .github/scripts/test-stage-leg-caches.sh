#!/usr/bin/env bash
# Exercise the same three stores and checksum lists used by the workflow.
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/stage-leg-caches.sh
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export HOME="$root/home" RUNNER_TEMP="$root/runner temp" GITHUB_OUTPUT="$root/output"
cd "$root"
pieces="$HOME/.cache/nupp/project-pieces"
modules=build/test-runner/.nupp-test-cache/modules
checkout=build/cache/modules
mkdir -p "$pieces/sub dir" "$modules" "$checkout" "$RUNNER_TEMP"
printf old > "$pieces/sub dir/changed"
printf same > "$modules/untouched"
printf obsolete > "$checkout/removed"
listing() { (cd "$1" && find . -type f -exec cksum {} + | LC_ALL=C sort -k3); }
listing "$pieces" > "$RUNNER_TEMP/leg-pieces-placed"
listing "$modules" > "$RUNNER_TEMP/leg-modules-placed"
listing "$checkout" > "$RUNNER_TEMP/leg-checkout-modules-placed"
bash "$script"
[[ ! -s "$GITHUB_OUTPUT" ]]

printf new > "$pieces/sub dir/changed"
printf 'binary\000data' > "$modules/new record"
rm "$checkout/removed"
printf 'added' > "$checkout/.hidden"
bash "$script"
[[ $(cat "$GITHUB_OUTPUT") == staged=true ]]
out="$RUNNER_TEMP/leg-caches-out"
cmp "$pieces/sub dir/changed" "$out/pieces/sub dir/changed"
cmp "$modules/new record" "$out/modules/new record"
cmp "$checkout/.hidden" "$out/checkout-modules/.hidden"
[[ $(find "$out" -type f | wc -l) -eq 3 ]]
