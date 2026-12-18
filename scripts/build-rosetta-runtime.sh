#!/usr/bin/env bash
# build-rosetta-runtime.sh — build an x86_64 Wine runtime for FineWine that runs under Rosetta 2.
#
# Experimental, and separate from FineWine's ARM64 runtime: Wine itself is x86_64 here and
# there is no FEX. It is for games whose anti-cheat refuses an ARM64 Windows (Azur Promilia).
# See docs/project-information/61-x86_64-runtime-under-rosetta.md.
#
#   source     Wine at the pinned commit (WINE_COMMIT) with patches/runtime, less the patches
#              named in `skip` below, then patches/rosetta. patches/ARM is not applied.
#   needs      scripts/build-rosetta-deps.sh run first; Homebrew's mingw-w64 and bison; and
#              what scripts/build-dxmt.sh needs (Xcode with the Metal toolchain, meson, ninja,
#              cmake, osslsigncode)
#   output     build/rosetta-runtime: Wine for x86_64 and i386, DXMT (built by
#              `DXMT_ARCH=x86_64 scripts/build-dxmt.sh all`), the x86_64 FreeType and GnuTLS
#              libraries, and runtime.json
#   test       tests/runtime/rosetta-nop.c is run in a new prefix (build/ros-smoke) at the end
#
# Usage:
#   scripts/build-rosetta-runtime.sh
#
# To use the result, copy build/rosetta-runtime into
# ~/Library/Application Support/FineWine/Runtimes/ and restart FineWine.
#
# Env: BUILD_DIR (default ./build), ROSETTA_DEPS (default $BUILD_DIR/ros-deps), JOBS (default 4),
#      WINE_COMMIT and WINE_TAG from finewine-sources.lock.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"
lock_load
build="${BUILD_DIR:-$REPO/build}"
src="$build/wine-public"
obj="$build/ros-obj"
stage="$build/rosetta-runtime"
deps="${ROSETTA_DEPS:-$build/ros-deps}"
export PATH="$(brew --prefix bison)/bin:$PATH"
mkdir -p "$obj"
if [ ! -d "$src/.git" ]; then
    git init -q "$src"
    git -C "$src" fetch --depth 1 https://github.com/wine-mirror/wine.git "$WINE_COMMIT"
    git -C "$src" checkout -q FETCH_HEAD
fi
lock_check Wine "$(git -C "$src" rev-parse HEAD)" "$WINE_COMMIT"
# These move Windows' fixed addresses and 32-bit programs for the ARM64 runtime, or build on
# the patches that do. An x86_64 Wine keeps the addresses Windows programs expect.
skip=" 0002 0003 0004 0005 0016 0020 0031 0034 0035 0036 0037 0043 0045 0048 0091 0101 0102 0150 0151 "
for patch in "$REPO"/patches/runtime/*.patch "$REPO"/patches/rosetta/*.patch; do
    name="${patch##*/}"
    case "$patch" in */runtime/*) [[ "$skip" == *" ${name%%-*} "* ]] && continue ;; esac
    [ -f "$REPO/patches/rosetta/replaces/$name" ] && patch="$REPO/patches/rosetta/replaces/$name"
    git -C "$src" apply --reverse --check "$patch" 2>/dev/null || git -C "$src" apply "$patch"
done
(cd "$src" && perl tools/make_requests)
cd "$obj"
"$src/configure" --build=x86_64-apple-darwin --host=x86_64-apple-darwin --enable-archs=x86_64,i386 i386_CFLAGS="-O1 -g0" \
    --prefix=/ --disable-tests --without-x --without-sdl --without-vulkan --without-krb5 \
    --without-gstreamer --without-gphoto --without-sane --without-pcap --without-usb --without-cups \
    CC="clang -arch x86_64" CXX="clang++ -arch x86_64" OBJC="clang -arch x86_64" CFLAGS="-O1 -g0" \
    FREETYPE_CFLAGS="-I$deps/include/freetype2" FREETYPE_LIBS="-L$deps/lib -lfreetype" \
    GNUTLS_CFLAGS="-I$deps/include" GNUTLS_LIBS="-L$deps/lib -lgnutls" --with-freetype --with-gnutls
make -j"${JOBS:-4}"
make install DESTDIR="$stage"
unix="$stage/lib/wine/x86_64-unix"
for name in libfreetype.6 libgnutls.30 libgmp.10 libhogweed.6 libnettle.8; do
    out="$stage/lib/$name.dylib"
    cp -L "$deps/lib/$name.dylib" "$out"
    chmod u+w "$out"
    install_name_tool -id "@loader_path/$name.dylib" "$out"
    while read -r ref; do
        install_name_tool -change "$ref" "@loader_path/${ref##*/}" "$out"
    done < <(otool -L "$out" | awk -v prefix="$deps/lib/" 'index($1,prefix)==1 {print $1}')
    codesign --force --sign - "$out"
    # Wine's loader does not take DYLD_FALLBACK_LIBRARY_PATH, so its modules find these
    # libraries through their own @loader_path rpath.
    ln -sf "../../$name.dylib" "$unix/$name.dylib"
done
cat > "$stage/runtime.json" <<JSON
{
  "formatVersion": 2,
  "id": "wine-rosetta-$WINE_TAG",
  "name": "Wine x64 (Rosetta, experimental)",
  "architecture": "x86_64",
  "wineVersion": "${WINE_TAG#wine-}",
  "loader": "bin/wine",
  "server": "bin/wineserver",
  "libraryPath": ["lib"],
  "capabilities": ["trustFineWineNVNGX", "dlss", "gpuIdentity", "metalHUD", "fullScreenModes", "roundedWindows", "macIcons", "compatSwitches", "rawMouse", "restoreGamma", "audioDevicePeriod", "nativeDisplayMode"]
}
JSON
DXMT_ARCH=x86_64 BUILD_DIR="$build" RUNTIME_DIR="$stage" WINE_OBJ="$obj" "$REPO/scripts/build-dxmt.sh" all
x86_64-w64-mingw32-gcc -D_WIN32_WINNT=0x0a00 -O1 "$REPO/tests/runtime/rosetta-nop.c" -o "$build/nop.exe"
export WINEPREFIX="$build/ros-smoke" DYLD_FALLBACK_LIBRARY_PATH="$stage/lib:/usr/lib"
export WINEDLLPATH="$stage/lib/dxmt" WINEDLLOVERRIDES="winemenubuilder.exe,mscoree,mshtml=d"
"$stage/bin/wine" "$build/nop.exe"
