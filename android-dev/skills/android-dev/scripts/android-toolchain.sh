#!/bin/bash
# Functions shared by the installer, its Ubuntu subprocesses and the isolated toolchain tests.
# Adapt only the requested SDK package. Never redirect another module's ndkVersion or ndkPath.

# User launchers only. Never load a user's profile during a privileged installation.
android_user_environment() {
    local tools=$1 explicit=$2 default_java=$JAVA_HOME d profile="$HOME/.antigem-build-env.sh"
    for d in "$ANDROID_HOME/platform-tools" "$ANDROID_HOME/cmdline-tools/latest/bin" "$tools/node/bin" \
            "$tools/flutter/bin" "$tools/adev-bin"; do
        [ -d "$d" ] || continue
        case ":$PATH:" in *":$d:"*) ;; *) PATH="$d:$PATH" ;; esac
    done
    if [ -f "$profile" ] && [ ! -L "$profile" ] && [ -O "$profile" ] &&
            [ "$(head -1 "$profile")" = '# AntiGem build environment v1' ]; then
        . "$profile"
    fi
    if [ -n "$explicit" ]; then JAVA_HOME=$default_java; fi
    case "$PATH:" in "$JAVA_HOME/bin:"*) ;; *) PATH="$JAVA_HOME/bin:$PATH" ;; esac
    export PATH JAVA_HOME
}

# Always disable provisioning in the managed setup. Fill in host defaults only if absent.
android_write_gradle_settings() (
    set -eu
    local file=$1 migrate=$2 aapt2=$3 input=/dev/null tmp
    if [ -L "$file" ] || { [ -e "$file" ] && [ ! -f "$file" ]; }; then
        echo "Review the custom Gradle settings path before setup: $file" >&2
        return 1
    fi
    if [ -f "$file" ]; then input=$file; fi
    tmp=$(mktemp "$file.new.XXXXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    awk -v migrate="$migrate" -v aapt2="$aapt2" '
        function defaultValue(key, value) { if (!(key in seen)) print key "=" value }
        {
            key = $0
            sub(/^[[:space:]]+/, "", key)
            sub(/[[:space:]:=].*/, "", key)
            if (key == "android.builder.sdkDownload" || key == "org.gradle.java.installations.auto-download") next
            seen[key] = 1
            print
        }
        END {
            print "android.builder.sdkDownload=false"
            print "org.gradle.java.installations.auto-download=false"
            if (migrate != 1) {
                defaultValue("android.aapt2FromMavenOverride", aapt2)
                defaultValue("org.gradle.jvmargs", "-Xmx2g -XX:MaxMetaspaceSize=768m -Dfile.encoding=UTF-8")
                defaultValue("org.gradle.vfs.watch", "false")
                defaultValue("kotlin.compiler.execution.strategy", "in-process")
                defaultValue("org.gradle.workers.max", "4")
                defaultValue("reactNativeArchitectures", "arm64-v8a")
            }
        }' "$input" > "$tmp"
    if [ -f "$file" ]; then chmod --reference="$file" "$tmp"; fi
    mv -f -- "$tmp" "$file"
)

android_prepare_ndk() (
    set -eu
    local ndk=$1 llvm=$2 major=$3 toolchain resources headers command file name
    toolchain="$ndk/toolchains/llvm/prebuilt/linux-x86_64"
    [ -f "$ndk/source.properties" ] && [ -d "$toolchain/sysroot" ] || return 1
    [[ "$major" =~ ^[0-9]+$ ]] || return 1
    [ "$(head -n1 "$toolchain/AndroidVersion.txt" | cut -d. -f1)" = "$major" ] || return 1
    [ -x "$llvm/bin/clang++" ] && [ -x "$llvm/bin/ld.lld" ] && [ -x "$llvm/bin/llvm-strip" ] || return 1
    "$llvm/bin/clang" --version | grep -q "clang version $major\\." || return 1
    resources="$toolchain/lib/clang/$major"
    headers="$llvm/lib/clang/$major/include"
    [ -d "$headers" ] && [ -d "$resources/lib/linux" ] || return 1
    local adapter="$toolchain/lib/clang/antigem"
    mkdir -p "$adapter"
    ln -sfn "$headers" "$adapter/include"
    ln -sfn "$resources/lib" "$adapter/lib"
    [ ! -d "$resources/share" ] || ln -sfn "$resources/share" "$adapter/share"

    # Preserve the NDK's target-specific launcher scripts and all Android headers and runtime libraries.
    for file in "$toolchain"/bin/*; do
        name=${file##*/}
        case "$name" in
            clang|clang++|clang-[0-9]*|*-clang|*-clang++) continue ;;
            ld|ld.lld|lld) ln -sfn "$llvm/bin/ld.lld" "$file" ;;
            *) if [ -x "$llvm/bin/$name" ]; then ln -sfn "$llvm/bin/$name" "$file"; fi ;;
        esac
    done
    for command in clang clang++; do
        file="$toolchain/bin/$command"
        {
            printf '#!/bin/bash\n'
            printf 'cc=%q\nresources=%q\nsysroot=%q\nlinker=%q\n' \
                "$llvm/bin/$command" "$adapter" "$toolchain/sysroot" "$llvm/bin/ld.lld"
            cat <<'WRAPPER'
link=(--rtlib=compiler-rt --unwindlib=libunwind "--ld-path=$linker")
for arg in "$@"; do
    case "$arg" in -c|-S|-E|-M|-MM|-fsyntax-only|--version|-v) link=(); break ;; esac
done
exec "$cc" -resource-dir "$resources" --sysroot="$sysroot" "${link[@]}" "$@"
WRAPPER
        } > "$file.antigem-new"
        chmod 755 "$file.antigem-new"
        mv -f "$file.antigem-new" "$file"
    done
    ln -sfn clang "$toolchain/bin/clang-$major"
    # ndk-build probes the NDK-supplied (x86) make first. Give it the host make.
    local host="$ndk/build/tools/ndk_bin_common.sh"
    # Google's launcher recognizes macOS arm64 but rejects Linux aarch64. The directory
    # name is the one AGP looks for even after the host tools have been replaced.
    if [ -f "$host" ] && ! grep -q 'aarch64)' "$host"; then
        sed -i '/^case \$HOST_ARCH in$/a\  aarch64) HOST_ARCH=x86_64;;' "$host"
        grep -q 'aarch64) HOST_ARCH=x86_64' "$host" || return 1
    fi
    # ndk-build invokes this interpreter to read AndroidManifest.xml and generate compile_commands.json.
    # Some NDKs ship x86-64 Python here, others have no interpreter and fall back to a missing "python".
    [ -x /usr/bin/python3 ] && [ -x /usr/bin/make ] || return 1
    mkdir -p "$ndk/prebuilt/linux-x86_64/bin" "$toolchain/python3/bin"
    ln -sfn /usr/bin/make "$ndk/prebuilt/linux-x86_64/bin/make"
    ln -sfn /usr/bin/python3 "$toolchain/python3/bin/python3"
    "$toolchain/python3/bin/python3" -c 'import json, xml.etree.ElementTree'
    local tmp
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    printf '#include <stdint.h>\nint32_t antigem_probe(void) { return 1; }\n' |
        "$toolchain/bin/clang" --target=aarch64-linux-android24 -x c - -fPIC -shared -o "$tmp/probe.so"
    "$toolchain/bin/llvm-strip" --strip-unneeded "$tmp/probe.so"
    echo "$major" > "$ndk/.antigem-llvm"
)

android_ndk_ready() {
    local ndk=$1
    [ -f "$ndk/source.properties" ] && [ -x "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" ] &&
        { [ "$(uname -m)" = x86_64 ] || { [ -s "$ndk/.antigem-llvm" ] &&
            [ "$(readlink "$ndk/toolchains/llvm/prebuilt/linux-x86_64/python3/bin/python3")" = /usr/bin/python3 ]; }; }
}

# The list is checked in full before fetching tools or changing the SDK. No arbitrary
# strings from Gradle files are ever interpolated into the setup shell.
android_valid_package() {
    case "$1" in
        platform-tools|'cmdline-tools;21.0') return 0 ;;
    esac
    [[ $1 =~ ^jdk\;[1-9][0-9]?$ ||
       $1 =~ ^platforms\;android-[0-9]+(\.[0-9]+)?(-(ext|beta|rc)[0-9]+)?$ ||
       $1 =~ ^platforms\;android-[A-Za-z][A-Za-z0-9]*(-[0-9]+)?$ ||
       $1 =~ ^build-tools\;[0-9]+\.[0-9]+\.[0-9]+(-rc[0-9]+)?$ ||
       $1 =~ ^ndk\;[0-9]+\.[0-9]+\.[0-9]+$ ||
       $1 =~ ^cmake\;[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]
}

# The setup tools need Java 17+. Keep the existing Java 21 default when available.
# A project can select an older JDK for its own invocation via ADEV_JAVA_VERSION.
android_java_home() {
    local root=$1 arch=$2 version=${3:-} folder
    if [ -n "$version" ]; then
        [[ $version =~ ^[1-9][0-9]?$ ]] || return 1
        folder="/usr/lib/jvm/java-$version-openjdk-$arch"
        [ -x "$root$folder/bin/javac" ] || return 1
        echo "$folder"
        return 0
    fi
    for folder in "$root/usr/lib/jvm/java-21-openjdk-$arch" "$root"/usr/lib/jvm/java-[1-9][0-9]-openjdk-"$arch"; do
        [ -x "$folder/bin/javac" ] || continue
        version=${folder##*/java-}
        [ "${version%%-*}" -ge 17 ] || continue
        echo "${folder#"$root"}"
        return 0
    done
    return 1
}

# On ARM64 the SDK's CMake archive has the wrong host architecture. Keep the
# SDK package metadata and install the same release's verified Kitware binaries.
android_prepare_cmake() (
    set -eu
    local dest=$1 version=$2 url archive expected tmp program
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    [ -f "$dest/package.xml" ] && [ -x /usr/bin/ninja ] || return 1
    tmp=$(mktemp -d "$dest/.antigem.XXXXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    url="https://github.com/Kitware/CMake/releases/download/v$version"
    archive="cmake-$version-linux-aarch64.tar.gz"
    curl -fsSL --retry 3 "$url/cmake-$version-SHA-256.txt" -o "$tmp/SHA256"
    expected=$(awk -v file="$archive" '$2==file {print $1; exit}' "$tmp/SHA256")
    [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || return 1
    curl -fsSL --retry 3 "$url/$archive" -o "$tmp/$archive"
    printf '%s  %s\n' "$expected" "$tmp/$archive" | sha256sum --check - || return 1
    tar -xzf "$tmp/$archive" -C "$tmp" --strip-components=1 --no-same-owner
    [ "$("$tmp/bin/cmake" --version | head -1)" = "cmake version $version" ] || return 1
    # Keep the downloaded SDK metadata and resources. A partial fetch never replaces a working CMake.
    mkdir -p "$dest/bin"
    local release="$dest/antigem-${expected:0:16}"
    if [ ! -d "$release" ]; then
        mkdir "$tmp/release"
        mv "$tmp/bin" "$tmp/share" "$tmp/release/"
        mv "$tmp/release" "$release"
    fi
    for program in cmake ctest cpack; do
        ln -sfn "$release/bin/$program" "$dest/bin/$program"
    done
    ln -sfn /usr/bin/ninja "$dest/bin/ninja"
    "$dest/bin/cmake" --version
    echo "$version" > "$dest/.antigem-cmake"
)
