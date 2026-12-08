#!/usr/bin/env bash
set -euo pipefail
route="$(dirname "$0")/route-mini-compiler.sh"
export GITHUB_REPOSITORY=nupp-lang/nupp GITHUB_RUN_ID=42 GITHUB_REF=refs/pull/1/merge
export BASE_REF=core-dev PINS=pins INPUTS=aabb LINUX=true MACOS=true
GITHUB_OUTPUT=$(mktemp)
export GITHUB_OUTPUT
trap 'unlink "$GITHUB_OUTPUT"' EXIT

gh() {
  case "$*" in
    *actions/caches*)
      [ "$MODE" != api-failure ] || return 1
      echo "nupp-corecli-v3-Linux-ARM64-pins-aarch64-unknown-linux-gnu-ubuntu24-arm64-123-aabb"
      echo "nupp-corecli-v3-macOS-ARM64-pins-aarch64-apple-darwin-macos15-456-ccdd"
      ;;
    *workflows/compiler.yml/runs*) printf '42\n99\n' ;;
    *runs/99/jobs*)
      jq -n --arg label "$LABEL" --argjson age "$AGE" --arg status "$STATUS" \
        '{jobs:[{status:$status,labels:[$label],created_at:((now - $age) | todateiso8601)}]}'
      ;;
    *) return 1 ;;
  esac
}
export -f gh
check() {
  : > "$GITHUB_OUTPUT"
  bash "$route"
  diff -u <(printf '%s\n' "$@") "$GITHUB_OUTPUT"
}
export MODE=normal LABEL=ubuntu-24.04-arm AGE=200 STATUS=queued
check linux=true macos=true
AGE=15 check linux=false macos=true
LABEL=windows-2022 check linux=false macos=true
STATUS=in_progress check linux=false macos=true
MODE=api-failure check linux=false macos=false
LINUX=false check macos=true
USE_MINI=true AGE=15 check linux=true macos=true
