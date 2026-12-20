#!/usr/bin/env bash
# Copy the Mini compiler artifact out of a PR-produced ZIP without executing it.
set -euo pipefail

archive=$1
destination=$2
key_limit=${3:-4096}
tar_limit=${4:-1073741824}
case "$archive" in
    [A-Za-z]:*) archive=$(cygpath -u "$archive") ;;
    /*) ;;
    *) archive="$PWD/$archive" ;;
esac
case "$destination" in
    [A-Za-z]:*) destination=$(cygpath -u "$destination") ;;
esac
unset UNZIP UNZIPOPT ZIPINFO ZIPINFOOPT

fail() {
    printf 'mini compiler archive: %s\n' "$1" >&2
    exit 1
}

[[ ! -e "$destination" && ! -L "$destination" ]] || fail 'the destination already exists'
[[ "$key_limit" =~ ^[1-9][0-9]{0,3}$ ]] && ((key_limit <= 4096)) || fail 'invalid compiler key limit'
[[ "$tar_limit" =~ ^[1-9][0-9]{0,9}$ ]] && ((tar_limit <= 1073741824)) || fail 'invalid compiler TAR limit'
umask 077
staging=$(mktemp -d "$(dirname -- "$destination")/.mini-handoff.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT

if ! unzip -Z1 "$archive" </dev/null | head -c 128 > "$staging/entries"; then
    fail 'cannot list archive members'
fi
if ! cmp -s "$staging/entries" <(printf '%s\n' compiler-key core-cli.tar) \
    && ! cmp -s "$staging/entries" <(printf '%s\n' core-cli.tar compiler-key); then
    fail 'unexpected archive members'
fi
rm -- "$staging/entries"

copy_member() {
    local name=$1 limit=$2 output="$staging/$1"
    if ! unzip -p "$archive" "$name" </dev/null | head -c "$((limit + 1))" > "$output"; then
        fail "cannot copy $name within its size limit"
    fi
    [[ -s "$output" && $(wc -c < "$output") -le $limit ]] || fail "unexpected size for $name"
}

copy_member compiler-key "$key_limit"
copy_member core-cli.tar "$tar_limit"
mv -- "$staging" "$destination"
trap - EXIT
