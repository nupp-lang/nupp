#!/usr/bin/env bash
# Stage only the files this job added or changed since restoring main.
set -euo pipefail
pieces="$HOME/.cache/nupp/project-pieces"
delta=.nupp-cache/project-delta
case ${1:-} in
  --restore-project)
    # Move the input aside. A later save must start with an empty directory.
    if [[ -d "$delta/pieces" ]]; then
      mkdir -p "$pieces"
      cp -R "$delta/pieces/." "$pieces/"
      mv "$delta" "$RUNNER_TEMP/restored-project-delta"
    fi
    exit 0 ;;
  --project-only) out=$delta ;;
  '') out="$RUNNER_TEMP/leg-caches-out" ;;
  *) exit 2 ;;
esac
mkdir -p "$out"
stage() {
  [ -d "$1" ] || return 0
  # Git Bash pays for three process starts per entry with a copy loop.
  # Feed each store's changed files to one pair of tar processes.
  mkdir -p "$out/$2"
  (cd "$1" && find . -type f -exec cksum {} +) \
    | LC_ALL=C sort | LC_ALL=C comm -13 <(LC_ALL=C sort "$3") - \
    | cut -d' ' -f3- | tr '\n' '\0' \
    | (cd "$1" && tar -cf - --null -T -) \
    | (cd "$out/$2" && tar -xf -)
}
stage "$pieces" pieces "$RUNNER_TEMP/leg-pieces-placed"
if [[ -z ${1:-} ]]; then
  stage build/test-runner/.nupp-test-cache/modules modules "$RUNNER_TEMP/leg-modules-placed"
  stage build/cache/modules checkout-modules "$RUNNER_TEMP/leg-checkout-modules-placed"
fi
if [ -n "$(find "$out" -type f -print -quit)" ]; then
  echo "staged=true" >> "$GITHUB_OUTPUT"
fi
