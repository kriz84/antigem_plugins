#!/bin/bash
# Optional integration test against an existing, prepared Linux ARM64 SDK. No downloads or SDK changes.
# bash android-dev/tests/test-native-tools.sh /path/to/sdk
set -euo pipefail
sdk=$(realpath "${1:?Provide the SDK that contains both test NDKs and CMake releases}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
unset NDK_HOST_PYTHON NDK_DEBUG ANDROID_NDK_HOME ANDROID_NDK_ROOT NDK_HOME
check_ndk() (
    local revision=$1 work="$tmp/$2" ndk="$sdk/ndk/$1"
    mkdir -p "$work/jni"
    cd "$work"
    echo '<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="dev.antigem.verify"><uses-sdk android:minSdkVersion="24"/></manifest>' > AndroidManifest.xml
    cat > jni/Android.mk <<'MK'
LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)
LOCAL_MODULE := verify
LOCAL_SRC_FILES := verify.c
include $(BUILD_SHARED_LIBRARY)
MK
    cat > jni/verify.c <<C
#include <android/ndk-version.h>
#if __NDK_MAJOR__ != ${revision%%.*} || __NDK_BUILD__ != ${revision##*.}
#error Wrong NDK headers
#endif
int toolchain_check(void) { return __NDK_BUILD__; }
C
    "$ndk/ndk-build" APP_ABI=arm64-v8a APP_PLATFORM=android-24 GEN_COMPILE_COMMANDS_DB=true -j1
    test -s libs/arm64-v8a/libverify.so
    python3 - "$ndk" <<'PY'
import json,sys
data=json.load(open("compile_commands.json"))
assert data and sys.argv[1] in str(data[0]), "different compiler in compile_commands.json"
PY
    echo "PASS $revision"
)
# Allow a single-revision SDK to verify e.g. the separate Termux:X11 build environment.
if [ "$#" -gt 1 ]; then
    shift
    for revision in "$@"; do
        [[ "$revision" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
        check_ndk "$revision" "ndk-$revision"
    done
    exit 0
fi
check_ndk 27.1.12297006 first
check_ndk 28.2.13676358 second
check_ndk 27.1.12297006 first-again
for version in 3.22.1 3.31.6; do
    bin="$sdk/cmake/$version/bin"
    src="$tmp/cmake-$version"
    mkdir "$src"
    cat > "$src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.20)
project(verify LANGUAGES C)
if(NOT CMAKE_VERSION VERSION_EQUAL EXPECTED)
    message(FATAL_ERROR "Unexpected CMake release")
endif()
add_executable(verify verify.c)
CMAKE
    echo 'int main(void) { return 0; }' > "$src/verify.c"
    "$bin/cmake" -S "$src" -B "$src/out" -G Ninja "-DCMAKE_MAKE_PROGRAM=$bin/ninja" "-DEXPECTED=$version"
    "$bin/cmake" --build "$src/out" -j1
    test -x "$src/out/verify"
    echo "PASS CMake $version"
done
