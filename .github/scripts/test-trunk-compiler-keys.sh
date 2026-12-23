#!/usr/bin/env bash
set -euo pipefail
driver="$(dirname "$0")/trunk-compiler-keys.sh"
markers=$(mktemp)
trap 'rm "$markers"' EXIT

family=nupp-corecli-v3-Linux-ARM64-pin-aarch64-unknown-linux-gnu-ubuntu24-
marker=nupp-corecli-at-v1-$family
a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
b=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
c=cccccccccccccccccccccccccccccccccccccccc
d=dddddddddddddddddddddddddddddddddddddddd

check() {
  local commits=$1 expected=$2 actual
  shift 2
  printf '%s\n' "$@" > "$markers"
  actual=$(MARKERS="$markers" TRUNK_COMMITS="$commits" bash "$driver" "$family")
  diff -u <(printf '%s\n' "$expected") <(printf '%s\n' "$actual")
}

check "$b $a" "${family}20251201.1-mid"$'\n'"${family}20251201.1-old" \
  "$marker$c-20251201.1-newer" "$marker$a-20251201.1-old" "$marker$b-20251201.1-mid"
check "$a $b" '' "$marker$c-20251201.1-newer"
check "$a $b" "${family}2-second" "$marker$a-2-second" "$marker$a-1-first" "$marker$b-2-second"
check "$a $b $c $d" "${family}1-a"$'\n'"${family}1-b"$'\n'"${family}1-c" \
  "$marker$a-1-a" "$marker$b-1-b" "$marker$c-1-c" "$marker$d-1-d"
other=nupp-corecli-at-v1-nupp-corecli-v3-Windows-X64-pin-x86_64-pc-windows-msvc-win22-
check "$a" '' "$other$a-1-x"

bash "$(dirname "$0")/test-archive-core-cli.sh"
