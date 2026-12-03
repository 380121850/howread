#!/bin/bash
# Cross-compile libhrfmt (AZW3/DOC/CBR converters) for HarmonyOS.
# Usage: bash build_hrfmt_harmony.sh [abi]   (default: arm64-v8a)
#
# Two stages:
#   1) libarchive 3.7.4 static (RAR/RAR5 reader only; no crypto/compression
#      backends, no CLI tools) - vendored under Builder/jni/libarchive-3.7.4
#   2) libhrfmt.so.1 = libmobi + antiword + hr_* wrappers, linked against the
#      libarchive static archive; staged into harmony/entry/libs/<abi>/
set -e

ABI="${1:-arm64-v8a}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
OHOS_SDK_NATIVE="${OHOS_SDK_NATIVE:-/docker/opt/deveco-sdk/command-line-tools/sdk/default/openharmony/native}"
CMAKE_BIN="$OHOS_SDK_NATIVE/build-tools/cmake/bin"
export PATH="$CMAKE_BIN:$PATH"

if [ ! -f "$OHOS_SDK_NATIVE/build/cmake/ohos.toolchain.cmake" ]; then
    echo "ERROR: ohos.toolchain.cmake not found under $OHOS_SDK_NATIVE" >&2
    exit 1
fi

LIBARCHIVE_ROOT="$REPO_ROOT/Builder/jni/libarchive-3.7.4"
if [ ! -d "$LIBARCHIVE_ROOT/libarchive" ]; then
    echo "ERROR: libarchive sources not found at $LIBARCHIVE_ROOT" >&2
    exit 1
fi

LA_BUILD="$SCRIPT_DIR/build-libarchive-$ABI"
HR_BUILD="$SCRIPT_DIR/build-hrfmt-$ABI"

if [ ! -f "$LA_BUILD/libarchive/libarchive.a" ]; then
    echo "=== [1/2] configuring libarchive for $ABI ==="
    "$CMAKE_BIN/cmake" -G Ninja \
        -DOHOS_STL=c++_shared \
        -DOHOS_ARCH=$ABI \
        -DOHOS_PLATFORM=OHOS \
        -DOHOS_SDK_NATIVE=$OHOS_SDK_NATIVE \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE="$OHOS_SDK_NATIVE/build/cmake/ohos.toolchain.cmake" \
        -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        -DENABLE_OPENSSL=OFF \
        -DENABLE_MBEDTLS=OFF \
        -DENABLE_NETTLE=OFF \
        -DENABLE_LIBB2=OFF \
        -DENABLE_LZ4=OFF \
        -DENABLE_LZO=OFF \
        -DENABLE_LZMA=OFF \
        -DENABLE_ZSTD=OFF \
        -DENABLE_BZip2=OFF \
        -DENABLE_LIBXML2=OFF \
        -DENABLE_EXPAT=OFF \
        -DENABLE_PCREPOSIX=OFF \
        -DENABLE_PCRE2POSIX=OFF \
        -DENABLE_ICONV=OFF \
        -DENABLE_TEST=OFF \
        -DENABLE_TAR=OFF \
        -DENABLE_CPIO=OFF \
        -DENABLE_CAT=OFF \
        -DENABLE_UNZIP=OFF \
        -DENABLE_INSTALL=OFF \
        -DENABLE_XATTR=OFF \
        -DENABLE_ACL=OFF \
        -DENABLE_ZLIB=ON \
        -S "$LIBARCHIVE_ROOT" \
        -B "$LA_BUILD"
    "$CMAKE_BIN/cmake" --build "$LA_BUILD" -j "$(nproc)"
else
    echo "=== [1/2] libarchive static already built: $LA_BUILD/libarchive/libarchive.a ==="
fi

echo "=== [2/2] configuring libhrfmt for $ABI ==="
"$CMAKE_BIN/cmake" -G Ninja \
    -DOHOS_STL=c++_shared \
    -DOHOS_ARCH=$ABI \
    -DOHOS_PLATFORM=OHOS \
    -DOHOS_SDK_NATIVE=$OHOS_SDK_NATIVE \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_TOOLCHAIN_FILE="$OHOS_SDK_NATIVE/build/cmake/ohos.toolchain.cmake" \
    -DLIBARCHIVE_STATIC="$LA_BUILD/libarchive/libarchive.a" \
    -DLIBARCHIVE_INCLUDE_DIR="$LIBARCHIVE_ROOT/libarchive" \
    -S "$SCRIPT_DIR" \
    -B "$HR_BUILD"
"$CMAKE_BIN/cmake" --build "$HR_BUILD" -j "$(nproc)"

SO_FILE="$HR_BUILD/libhrfmt.so.1"
if [ ! -f "$SO_FILE" ]; then
    echo "ERROR: libhrfmt.so.1 not produced" >&2
    exit 1
fi

STAGED="$REPO_ROOT/harmony/entry/libs/$ABI"
mkdir -p "$STAGED"
cp -f "$SO_FILE" "$STAGED/libhrfmt.so.1"
"$OHOS_SDK_NATIVE/llvm/bin/llvm-strip" --strip-debug "$STAGED/libhrfmt.so.1"

echo ""
echo "=== BUILD OK: $SO_FILE ==="
ls -lh "$STAGED/libhrfmt.so.1"
echo "=== STAGED: $STAGED/libhrfmt.so.1 ==="
