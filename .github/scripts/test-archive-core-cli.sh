#!/usr/bin/env bash
# Exercise the artifact boundary with a tiny compiler and real tar.
set -euo pipefail
archive="$(cd "$(dirname "$0")" && pwd)/archive-core-cli.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
generation=$(printf '%064d' 1)
cli=.nupp/core-cli
chunks=$cli/chunks/$generation
mkdir -p "$chunks" "$cli/chunks/old" "$cli/$generation" bin
echo "$generation" > "$cli/current"
echo compiler > "$cli/$generation/compiler.bundle"
echo unrelated > "$cli/chunks/old/nupp.lua.chunk"
echo unrelated > "$chunks/other.chunk"
cat > bin/nupp <<'STUB'
#!/usr/bin/env bash
set -eu
[[ $* == 'test --scope=all --lane=shared --list-suites' ]]
echo called >> calls
d=.nupp/core-cli/chunks/$(cat .nupp/core-cli/current)
printf 'nupp-core-chunk 0000000000000000 4\n' > "$d/nupp.lua.chunk"
cp "$d/nupp.lua.chunk" "$d/tests_groups.nupp.chunk"
case ${SCENARIO:-} in
  moved|moved-failed)
    printf '%064d\n' 2 > .nupp/core-cli/current
    [[ $SCENARIO == moved ]] ;;
  failed) exit 1 ;;
  incomplete) rm "$d/tests_groups.nupp.chunk" ;;
esac
STUB
chmod +x bin/nupp
check() {
  GITHUB_JOB=$1 bash "$archive" "$dir/compiler.tar"
  tar -tf compiler.tar > contents
  grep -Fxq "core-cli/$generation/compiler.bundle" contents
  grep -Fxq 'core-cli/current' contents
  if grep -Eq '(other.chunk|chunks/old)' contents; then exit 1; fi
}
check build-linux-x64
[[ ! -e calls ]]
check build-windows-arm64
[[ $(grep -c '\.chunk$' contents) == 2 ]]
mkdir restored
tar -xf compiler.tar -C restored
for name in nupp.lua tests_groups.nupp; do
  cmp "$chunks/$name.chunk" "restored/${chunks#.nupp/}/$name.chunk"
done
SCENARIO=failed check build-linux 2>warning
grep -q 'Could not prime' warning
if grep -q 'chunks/' contents; then exit 1; fi
SCENARIO=incomplete check build-macos
if grep -q 'chunks/' contents; then exit 1; fi
for mode in moved moved-failed; do
  echo "$generation" > "$cli/current"
  if SCENARIO=$mode GITHUB_JOB=build-linux bash "$archive" "$dir/compiler.tar" 2>warning; then
    echo "Published a changed compiler ($mode)" >&2
    exit 1
  fi
  grep -q "Discovery changed the compiler generation" warning
done
