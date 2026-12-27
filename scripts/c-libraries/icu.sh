# Sourced by native-libraries with verified inputs and an owned staging tree.
# The core bridge maps international domain names with ICU's UTS #46 (IDNA)
# service and uses nothing else of ICU. Linux has no ICU with a stable library
# name, so the bridge links this one statically, with that service's data alone.
[ "$SYSTEM" = linux ] || die 'ICU is built for Linux; macOS and Windows have their own'
case "$CC" in
    *clang*) cxx=$(printf '%s\n' "$CC" | sed 's/clang/clang++/') ;;
    *gcc*) cxx=$(printf '%s\n' "$CC" | sed 's/gcc/g++/') ;;
    cc | */cc) cxx="${CC%cc}c++" ;;
    *) die "no C++ compiler is known for $CC" ;;
esac
command -v "$cxx" >/dev/null 2>&1 || die "ICU needs a C++ compiler: $cxx"
mkdir "$staged/build"
(cd "$staged/build"
 # The archives go into a position-independent executable.
 position="-O2 -fPIC -ffile-prefix-map=$staged=. $floor"
 CC="$CC" CXX="$cxx" CFLAGS="$position ${CFLAGS:-}" CXXFLAGS="$position ${CXXFLAGS:-}" \
    sh "$source/source/configure" --enable-static --disable-shared --with-data-packaging=static \
    --disable-tests --disable-samples --disable-extras --disable-icuio --disable-layoutex >&2
 make -j "$JOBS" >&2
 # Package the data again, holding only the UTS #46 mapping: the whole of it
 # is thirty megabytes.
 data=$(find "$source/source/data/in" -name 'icudt*l.dat')
 [ -f "$data" ] || die 'ICU has no little-endian data archive'
 bin/icupkg --list "$data" | tr -d '\r' | sed '/^$/d' > everything.txt
 grep -qx 'uts46\.nrm' everything.txt || die 'ICU data lacks uts46.nrm'
 grep -vx 'uts46\.nrm' everything.txt > unused.txt
 # icupkg names every item after the file it writes, so the name is kept.
 mkdir trimmed
 bin/icupkg --remove unused.txt "$data" "trimmed/${data##*/}" >&2
 mv "trimmed/${data##*/}" "$data"
 make -C data clean >&2
 make -C data >&2)
mkdir -p "$install/lib" "$install/include/unicode"
cp "$staged/build/lib/libicuuc.a" "$staged/build/lib/libicudata.a" "$install/lib/"
cp "$source"/source/common/unicode/*.h "$install/include/unicode/"
[ "$(wc -c < "$install/lib/libicudata.a")" -lt 1048576 ] || die 'the ICU data was not trimmed'
license="$source/LICENSE"
