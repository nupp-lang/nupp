#!/bin/sh
# Build the independent Lua oracle for the Linux differential job.
set -eu

destination=$1
version=5.5.1
digest=1c4b4068d67061f2a2231ad2b5422e77acea1487ea9890f6320af614f4373dce
source="$destination/lua-$version"
archive="$source.tar.gz"

mkdir -p "$destination"
curl --fail --silent --show-error --location --retry 4 \
    "https://www.lua.org/ftp/lua-$version.tar.gz" --output "$archive"
printf '%s  %s\n' "$digest" "$archive" | sha256sum -c - >&2
tar -xzf "$archive" -C "$destination"
make -C "$source" -j2 posix >&2

reference="$source/src/lua"
"$reference" -e 'assert(_VERSION == "Lua 5.5")'
printf '%s\n' "$reference"
