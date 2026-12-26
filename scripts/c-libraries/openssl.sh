# Sourced by native-libraries with verified inputs and an owned staging tree.
case "$TARGET" in
    aarch64-apple-darwin) configure=darwin64-arm64-cc ;;
    x86_64-apple-darwin) configure=darwin64-x86_64-cc ;;
    x86_64-unknown-linux-gnu) configure=linux-x86_64 ;;
    aarch64-unknown-linux-gnu) configure=linux-aarch64 ;;
    x86_64-pc-windows-msvc) configure=VC-WIN64A ;;
    aarch64-pc-windows-gnullvm) configure="--config=$ROOT/scripts/c-libraries/opensslmingwarm64.conf mingwarm64" ;;
esac
assembly=''
# MSVC builds deliberately need no unpinned external assembler.
if [ "$SYSTEM" = windows ]; then assembly=no-asm; fi
# A library loads no config file unless a program names one. On Windows the
# folders for config, engines and modules come from the registry key named here
# ("OpenSSL-VERSION-nupp"), and there are none without it.
config=no-autoload-config
if [ "$SYSTEM" = windows ]; then config="$config -DOSSL_WINCTX=nupp"; fi
# The header $floor names reads glibc's feature macros ahead of each source, too
# early for the _GNU_SOURCE that OpenSSL's own sources define.
if [ -n "$floor" ]; then config="$config -D_GNU_SOURCE"; fi
# The libraries alone: the bridge and curl link them, and nothing runs the
# openssl program, whose MinGW ARM64 link needs upstream's MinGW targets.
if [ "$TARGET" = aarch64-pc-windows-gnullvm ]; then
    msys2 "cd '$source' && CC='$CC' perl Configure $configure shared no-tests no-docs no-quic no-cms $config \
        $assembly --prefix='$install' --openssldir='$install/ssl' --libdir=lib >&2 \
        && make -j $JOBS build_libs >&2 && make install_dev install_runtime_libs >&2" ||
        die 'OpenSSL build failed'
else
(cd "$source"
 if [ "$SYSTEM" = darwin ]; then
    SDKROOT=${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}
    export SDKROOT
 fi
 CC="$CC" perl Configure "$configure" shared no-tests no-docs no-quic no-cms $config \
    $assembly ${floor:+"$floor"} --prefix="$install" --openssldir="$install/ssl" --libdir=lib >&2
 if [ "$SYSTEM" = windows ]; then
    nmake >&2
    nmake install_sw >&2
 else
    make -j "$JOBS" >&2
    make install_sw >&2
 fi)
fi
license="$source/LICENSE.txt"
