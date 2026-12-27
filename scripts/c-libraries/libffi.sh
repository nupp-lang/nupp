# Sourced by native-libraries with verified inputs and an owned staging tree.
# The core uses the pinned libffi on Unix and the matching Windows ABI.
case "$SYSTEM:$TARGET" in
    windows:aarch64-pc-windows-gnullvm | windows:x86_64-pc-windows-msvc) ;;
    windows:*) die 'libffi provisioning needs LLVM MinGW on ARM64 Windows or MSVC on x64 Windows' ;;
esac
mkdir -p "$staged/build"
if [ "$TARGET" = aarch64-pc-windows-gnullvm ]; then
    # Autotools runs in MSYS2's shell (native-libraries, msys2).
    msys2 "cd '$staged/build' && '$source/configure' --host=aarch64-w64-mingw32 --prefix='$install' \
        --libdir='$install/lib' --disable-static --enable-shared --disable-docs --disable-symvers CC='$CC' >&2 \
        && make -j $JOBS >&2 && make install >&2" || die 'libffi build failed'
elif [ "$TARGET" = x86_64-pc-windows-msvc ]; then
    # Upstream msvcc supplies the x64 assembler and the linked CRT. MSYS2
    # supplies the POSIX build tools while inheriting the Visual Studio SDK.
    msys_bin="${NUPP_MSYS2_ROOT:-/c/msys64}/usr/bin"
    msys_shell="$msys_bin/bash.exe"
    [ -x "$msys_shell" ] || die "MSYS2 is required at $msys_shell"
    [ -x "$msys_bin/make.exe" ] || die 'install the MSYS2 make package for x64 libffi'
    [ -n "${VCToolsInstallDir:-}" ] && [ -n "${INCLUDE:-}" ] && [ -n "${LIB:-}" ] ||
        die 'initialize the x64 MSVC build environment for libffi'
    msvc_bin="$(cygpath -u "$VCToolsInstallDir")/bin/Hostx64/x64"
    [ -x "$msvc_bin/link.exe" ] || die 'x64 MSVC linker is required for libffi'
    MSYSTEM=MINGW64 MSYS2_PATH_TYPE=inherit MSYS2_ARG_CONV_EXCL='*' "$msys_shell" --noprofile --norc -c '
        set -eu
        unset MSYS2_ARG_CONV_EXCL
        cd "$(cygpath -u "$1")"
        source=$(cygpath -u "$2")
        install=$(cygpath -u "$3")
        export PATH="$(cygpath -u "$4"):/usr/bin:$PATH"
        # Git Bash and MSYS2 do not share the MSVC environment automatically.
        export INCLUDE="$6" LIB="$7" LIBPATH="$8"
        export CPPFLAGS="$9" CFLAGS="${10:--O2}"
        # The DLL enters the byte-for-byte seed verification.
        ldflags=${11}
        export LDFLAGS="${ldflags:+$ldflags }-Xlinker -Brepro"
        compiler="$source/msvcc.sh -m64"
        CC="$compiler" CXX="$compiler" LD=link CPP="cl -nologo -EP" CXXCPP="cl -nologo -EP" \
            CPPFLAGS="${CPPFLAGS:+$CPPFLAGS }-DFFI_BUILDING_DLL" "$source/configure" \
            --host=x86_64-w64-mingw32 --prefix="$install" --libdir="$install/lib" \
            --disable-static --enable-shared --disable-docs --disable-symvers
        # A native Windows make cannot stat the POSIX paths in these
        # makefiles and tries to regenerate the pinned release inputs.
        /usr/bin/make -j "$5"
        # With MSVC, libtool installs the DLL under the unversioned .lib
        # name or asks for an import archive it never linked. Stage the
        # DLL and the corresponding import archive written by the linker.
        set -- .libs/libffi-*.dll
        [ "$#" -eq 1 ] && [ -f "$1" ] || {
            printf "%s\n" "libffi did not build one MSVC DLL" >&2
            exit 1
        }
        mkdir -p "$install/include" "$install/lib"
        cp include/ffi.h include/ffitarget.h "$install/include/"
        cp "$1" "$install/lib/"
        cp "${1%.dll}.lib" "$install/lib/libffi.lib"
    ' libffi-msvc "$staged/build" "$source" "$install" "$msvc_bin" "$JOBS" \
        "$INCLUDE" "$LIB" "${LIBPATH:-}" "${CPPFLAGS:-}" "${CFLAGS:-}" "${LDFLAGS:-}" >&2
else
    # Configure's own default flags, which naming CFLAGS would replace.
    if [ -n "$floor" ]; then CFLAGS="${CFLAGS:--g -O2} $floor"; export CFLAGS; fi
    (cd "$staged/build"; "$source/configure" --prefix="$install" --libdir="$install/lib" \
        --disable-static --enable-shared --disable-docs CC="$CC" >&2)
    make -C "$staged/build" -j "$JOBS" >&2
    make -C "$staged/build" install >&2
fi
# The artifact-relative import has one name on every core system; Windows
# appends .dll to a name without an extension, so its file carries one.
# This alias and the matching upstream headers enter the verified manifest.
case "$SYSTEM" in
    darwin) ln -s libffi.dylib "$install/lib/libnuppffi" ;;
    linux) ln -s libffi.so "$install/lib/libnuppffi" ;;
    windows)
        case "$TARGET" in
            x86_64-pc-windows-msvc) set -- "$install"/lib/libffi-*.dll ;;
            *) set -- "$install"/bin/libffi*.dll ;;
        esac
        [ "$#" -eq 1 ] && [ -f "$1" ] || die 'libffi installed no single DLL'
        cp "$1" "$install/lib/libnuppffi.dll"
        ;;
esac
# Reject layout/configuration drift before publishing a consumable artifact.
# Use the same compiler flags that configured the library and matching headers.
if [ "$TARGET" = x86_64-pc-windows-msvc ]; then
    clang --target=x86_64-pc-windows-msvc -fms-runtime-lib=dll -Xlinker -NODEFAULTLIB:libcmt \
        ${CPPFLAGS:-} ${CFLAGS:-} \
        -UNDEBUG -std=c11 -Wall -Wextra -Werror -I"$(cygpath -m "$install/include")" \
        "$(cygpath -m "$ROOT/scripts/c-libraries/libffiprobe.c")" "$(cygpath -m "$install/lib/libffi.lib")" \
        -o "$(cygpath -m "$staged/libffi-layout.exe")" >&2
    cp "$install/lib/libnuppffi.dll" "$staged/$(basename "$1")"
    "$staged/libffi-layout.exe" >&2
elif [ "$SYSTEM" = windows ]; then
    "$CC" ${CPPFLAGS:-} ${CFLAGS:-} -UNDEBUG -std=c11 -Wall -Wextra -Werror -I"$install/include" \
        "$ROOT/scripts/c-libraries/libffiprobe.c" "$install/lib/libffi.dll.a" -o "$staged/libffi-layout.exe" >&2
    cp "$install/lib/libnuppffi.dll" "$staged/$(basename "$1")"
    "$staged/libffi-layout.exe" >&2
else
    "$CC" ${CPPFLAGS:-} ${CFLAGS:-} -UNDEBUG -std=c11 -Wall -Wextra -Werror -I"$install/include" \
        "$ROOT/scripts/c-libraries/libffiprobe.c" "$install/lib/libnuppffi" \
        -Wl,-rpath,"$install/lib" -o "$staged/libffi-layout" >&2
    "$staged/libffi-layout" >&2
fi
license="$source/LICENSE"
