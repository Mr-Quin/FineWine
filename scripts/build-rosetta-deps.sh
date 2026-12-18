#!/usr/bin/env bash
# build-rosetta-deps.sh — build the x86_64 libraries the Rosetta runtime's Wine links to.
#
# FreeType, GMP, Nettle and GnuTLS, for x86_64, into build/ros-deps. Homebrew's are arm64 only.
# FreeType, GMP and GnuTLS come from CrossOver's source archive and Nettle from ftp.gnu.org,
# each checked against its checksum in finewine-sources.lock.
#
# Usage:
#   scripts/build-rosetta-deps.sh
#
# Env: BUILD_DIR (default ./build), ROSETTA_DEPS (default $BUILD_DIR/ros-deps), JOBS (default 4).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"
lock_load
build="${BUILD_DIR:-$REPO/build}"
SRC="$build/deps-src"
PREFIX="${ROSETTA_DEPS:-$build/ros-deps}"
JOBS="${JOBS:-4}"
mkdir -p "$SRC" "$PREFIX"
cd "$SRC"

fetch() {
    local url=$1 digest=$2 archive=${1##*/}
    if [[ ! -f "$archive" ]]; then
        curl -fL "$url" -o "$archive.part"
        mv "$archive.part" "$archive"
    fi
    echo "$digest  $archive" | shasum -a 256 -c -
}

archive="crossover-sources-$CROSSOVER_SOURCES_VERSION.tar.gz"
fetch "https://media.codeweavers.com/pub/crossover/source/$archive" "$CROSSOVER_SOURCES_SHA256"
fetch "https://ftp.gnu.org/gnu/nettle/nettle-$NETTLE_VERSION.tar.gz" "$NETTLE_SHA256"
tar xzf "$archive" sources/gnutls/gmp sources/gnutls/gnutls sources/freetype
tar xzf "nettle-$NETTLE_VERSION.tar.gz"

cmake -S sources/freetype -B "$build/ft" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_INSTALL_NAME_DIR="$PREFIX/lib" -DCMAKE_OSX_ARCHITECTURES=x86_64 -DFT_DISABLE_PNG=ON \
    -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON -DFT_DISABLE_BZIP2=ON -DFT_DISABLE_ZLIB=ON
cmake --build "$build/ft" --target install --parallel "$JOBS"

export CC="clang -arch x86_64" CXX="clang++ -arch x86_64"
export CFLAGS="-O1" CPPFLAGS="-I$PREFIX/include" LDFLAGS="-L$PREFIX/lib"
build_autotools() (
    local name="$1" dir="$2"
    shift 2
    mkdir -p "$SRC/build-$name"
    cd "$SRC/build-$name"
    "$dir/configure" --host=x86_64-apple-darwin --build=x86_64-apple-darwin \
        --prefix="$PREFIX" --enable-shared --disable-static "$@"
    make -j"$JOBS"
    make install
)
build_autotools gmp "$SRC/sources/gnutls/gmp" --disable-assembly

build_autotools nettle "$SRC/nettle-$NETTLE_VERSION" --disable-documentation --disable-openssl \
  --with-include-path="$PREFIX/include" --with-lib-path="$PREFIX/lib"

export NETTLE_CFLAGS="-DFINEWINE_DEPS" NETTLE_LIBS="-lnettle"
export HOGWEED_CFLAGS="-DFINEWINE_DEPS" HOGWEED_LIBS="-lhogweed"
export GMP_CFLAGS="-DFINEWINE_DEPS" GMP_LIBS="-lgmp"
build_autotools gnutls "$SRC/sources/gnutls/gnutls" \
  --with-included-libtasn1 --with-included-unistring --without-p11-kit --without-idn --disable-gost \
  --without-brotli --without-zstd --without-tpm --without-tpm2 --without-zlib \
  --disable-doc --disable-manpages --disable-tools --disable-tests --disable-cxx --disable-nls \
  --disable-guile --disable-full-test-suite --disable-libdane --disable-openssl-compatibility

