#!/data/data/com.termux/files/usr/bin/bash
# AntiGem · Android development setup (Kotlin / Jetpack Compose, Flutter, React Native) for Termux + proot-distro
# Ubuntu. AntiGem's Settings → Android Development runs these steps; you (or an agent) can run them in the terminal.
#
#   bash android-setup.sh help                list the steps
#   bash android-setup.sh packages ...        install a reviewed list of SDK package IDs
#   bash android-setup.sh container base      any steps, in the order given
#
# It shares the 'ubuntu' container (and Java 21 and Node.js) with REA, so nothing is installed twice.
# Source: antigem_plugins/android-dev/skills/android-dev/scripts/ (AntiGem downloads it into $PREFIX/share/antigem-android/).
set -uo pipefail

say() { printf '==> %s\n' "$*"; }
ok() { printf '✓ %s\n' "$*"; }
die() { printf '✗ %s\n' "$*" >&2; exit 1; }

# Where the tools run. In AntiGem's terminal (Termux): a proot-distro Ubuntu container. In AntiGem's Ubuntu chroot
# (rooted phones): that Ubuntu itself, no container. There AntiGem runs this script inside the chroot as root with
# ANTIGEM_RUNTIME=chroot and ANTIGEM_USER=<the chroot's user>: the tools go to /opt/antigem, the commands to
# /usr/local/bin, Gradle's settings and the projects to the user's home, and the SDK and Flutter belong to the user
# (Gradle and Flutter write into them while building). Ubuntu's own arm64 aapt2, adb, fastboot and qemu-user replace
# Termux's builds.
# The chroot APK can use either one (it switches between them), so the script also checks where it really is: Android
# has no /usr, so an Ubuntu apt-get there means Ubuntu itself; under proot (the container entered with proot-distro
# login) the process is traced by proot. A runtime that does not match the place stops here, before anything installs
# into the wrong one. Without ANTIGEM_RUNTIME the place decides.
HOST=termux
if [ -f /etc/os-release ] && [ -x /usr/bin/apt-get ]; then
    HOST=chroot
    tp=$(sed -n 's/^TracerPid:[[:space:]]*//p' /proc/self/status 2>/dev/null)
    if [ -n "$tp" ] && [ "$tp" != 0 ] && grep -qi proot "/proc/$tp/comm" 2>/dev/null; then HOST=proot; fi
fi
[ "$HOST" = proot ] && die "This is inside the proot-distro container. Run the script in AntiGem's terminal (Termux), outside the container: type exit first."
RUNTIME="${ANTIGEM_RUNTIME:-$HOST}"
case "$RUNTIME" in
    chroot | termux) ;;
    *) die "Unknown ANTIGEM_RUNTIME '$RUNTIME': use chroot (AntiGem's Ubuntu chroot) or termux (proot-distro container)" ;;
esac
[ "$RUNTIME" = chroot ] && [ "$HOST" = termux ] && die "ANTIGEM_RUNTIME=chroot, but this is Termux (AntiGem's own environment), not the Ubuntu chroot. Run it inside the chroot, or without ANTIGEM_RUNTIME here to use the proot container."
[ "$RUNTIME" = termux ] && [ "$HOST" = chroot ] && die "ANTIGEM_RUNTIME=termux, but this is the Ubuntu chroot. Run it here as: sudo env ANTIGEM_RUNTIME=chroot bash $0 ${*:-help}"
C="${ADEV_CONTAINER:-ubuntu}"
IMAGE="${ADEV_IMAGE:-ubuntu:24.04}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="files.json android-setup.sh android-toolchain.sh adev adev-new adev-chroot"
# shellcheck source=android-toolchain.sh
source "$HERE/android-toolchain.sh" || die "Update all Android setup files together."
if [ "$RUNTIME" = chroot ]; then
    [ "$(id -u)" = 0 ] || die "In the Ubuntu chroot this script runs as root: sudo env ANTIGEM_RUNTIME=chroot bash $0 ${*:-help}"
    U="${ANTIGEM_USER:-${SUDO_USER:-}}"
    UH=""
    [ -n "$U" ] && UH=$(getent passwd "$U" | cut -d: -f6)
    [ -n "$UH" ] || { U=""; UH=/root; }
    export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive
    ROOTFS=""
    T=/opt/antigem/tools
    NVM_HOME=/opt/antigem/nvm
    SHARE=/opt/antigem/share/antigem-android
    BIN=/usr/local/bin
    SDK=/opt/antigem/android-sdk
    GH="$UH/.gradle"
    PROJECTS="$UH/AndroidProjects"
    AAPT2=/usr/bin/aapt2
    QEMU=/usr/bin/qemu-x86_64
    ADB=/usr/bin/adb
else
    P=/data/data/com.termux/files/usr
    H=/data/data/com.termux/files/home
    export PREFIX="$P" PATH="$P/bin:$PATH" TMPDIR="${TMPDIR:-$P/tmp}" DEBIAN_FRONTEND=noninteractive
    ROOTFS="$P/var/lib/proot-distro/containers/$C/rootfs"
    T=/root/tools
    NVM_HOME=/root/.nvm
    SHARE="$P/share/antigem-android"
    BIN="$P/bin"
    SDK=/root/android-sdk
    GH=/root/.gradle
    PROJECTS="$H/AndroidProjects"
    AAPT2="$P/bin/aapt2"
    QEMU="$P/bin/qemu-x86_64"
    ADB="$P/bin/adb"
fi
NODE_MAJOR=24
NVM_VERSION=v0.40.3
# Package IDs are supplied by the confirmed plan, never filled in from a template.
KEEP="-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"
# Ubuntu's name for this CPU, in its JDK folder (java-21-openjdk-arm64 / -amd64)
case "$(uname -m)" in x86_64) DEB_ARCH=amd64 ;; *) DEB_ARCH=arm64 ;; esac
JAVA_HOME_IN=$(android_java_home "$ROOTFS" "$DEB_ARCH") || JAVA_HOME_IN=""
IN_PATH=$T/adev-bin:$T/flutter/bin:$T/node/bin:$SDK/cmdline-tools/latest/bin:$SDK/platform-tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

has_container() { [ -x "$ROOTFS/usr/bin/apt-get" ]; }
need_container() { has_container || die "The '$C' Ubuntu container is not installed yet. Run the 'container' step first."; }
# Runs a bash script inside the container (in the chroot: right here, as root), with a clean environment (no Termux PATH)
inside() {
    if [ "$RUNTIME" = chroot ]; then
        /usr/bin/env -i HOME=/root TERM=dumb LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive "PATH=$IN_PATH" "JAVA_HOME=$JAVA_HOME_IN" \
            "ANDROID_HOME=$SDK" "ANDROID_SDK_ROOT=$SDK" "GRADLE_USER_HOME=$GH" /bin/bash -c "$1"
        return
    fi
    proot-distro login "$C" --shared-tmp -b "$H:/data/user/0/com.termux/files/home" -- /usr/bin/env -i HOME=/root TERM=dumb LANG=C.UTF-8 \
        DEBIAN_FRONTEND=noninteractive "PATH=$IN_PATH" "JAVA_HOME=$JAVA_HOME_IN" "ANDROID_HOME=$SDK" "ANDROID_SDK_ROOT=$SDK" \
        /bin/bash -c "$1"
}

# In the chroot: runs a command as the chroot's user (their HOME, files they own). In Termux: as is.
as_user() {
    if [ "$RUNTIME" = chroot ] && [ -n "$U" ]; then
        runuser -u "$U" -- /usr/bin/env HOME="$UH" LANG=C.UTF-8 "PATH=$PATH" "$@"
    else
        "$@"
    fi
}

# In the chroot: gives these folders (whole trees) to the user, so their builds can write in them. In Termux: nothing.
give_user() {
    [ "$RUNTIME" = chroot ] && [ -n "$U" ] || return 0
    local d
    for d in "$@"; do [ -e "$d" ] && chown -R "$U:$(id -gn "$U")" "$d"; done
    return 0
}

TERMUX_UPDATED=""
termux_install() {
    [ "$RUNTIME" = chroot ] && die "Termux packages ($*) are not used in the Ubuntu chroot"
    dpkg --configure -a >/dev/null 2>&1   # finishes an install that was stopped half way
    if [ -z "$TERMUX_UPDATED" ]; then apt-get update -q || die "apt-get update failed in Termux (check the network, or run: pkg upgrade)"; TERMUX_UPDATED=1; fi
    # shellcheck disable=SC2086
    apt-get install -y -q $KEEP "$@" || die "Could not install $* in Termux"
}

ZIPALIGN=/usr/bin/zipalign
IN_UPDATED=""
ubuntu_install() {
    need_container
    local update=""
    [ -z "$IN_UPDATED" ] && update="apt-get update -q && "
    inside "dpkg --configure -a >/dev/null 2>&1; ${update}apt-get install -y -q --no-install-recommends $KEEP $*" || die "Could not install $* in Ubuntu"
    IN_UPDATED=1
}

need_in() { # need_in <path inside the container> <step that provides it>
    [ -e "$ROOTFS$1" ] || die "Needs the '$2' step first."
}

# ---------------- steps ----------------

step_container() {
    if [ "$RUNTIME" = chroot ]; then
        ok "The Android tools install straight into AntiGem's Ubuntu chroot: $(grep -m1 '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d'"' -f2)"
        return 0
    fi
    command -v proot-distro >/dev/null 2>&1 || termux_install proot-distro
    if has_container; then
        ok "Container '$C' is installed: $(grep -m1 '^PRETTY_NAME=' "$ROOTFS/etc/os-release" 2>/dev/null | cut -d'"' -f2)"
        return 0
    fi
    if [ -d "$P/var/lib/proot-distro/containers/$C" ]; then
        die "A container named '$C' exists but is not an apt-based distribution. Remove it (proot-distro remove $C) or set ADEV_CONTAINER to another name."
    fi
    say "Installing $IMAGE as container '$C' (about 30 MB download)…"
    if [ "$C" = ubuntu ]; then proot-distro install "$IMAGE"; else proot-distro install -n "$C" "$IMAGE"; fi
    has_container || die "proot-distro could not create the container"
    ok "Container '$C' installed"
}

step_base() {
    # zip/unzip/xz/git: Flutter; python3: some Gradle and npm scripts; binutils: native object tools
    say "Installing base tools in Ubuntu (curl, git, zip, unzip, xz, Python, binutils, procps)…"
    ubuntu_install ca-certificates curl xz-utils procps file zip unzip python3 git binutils
    ok "Base tools installed"
}

# Keep setup of the host separate from adding revisions to an existing SDK.
android_bootstrap() {
    inside "
set -e
mkdir -p $SDK/cmdline-tools
cd $SDK/cmdline-tools
if [ ! -f latest/lib/sdkmanager-classpath.jar ]; then
    [ ! -e latest ] || { echo 'A different command-line tools installation exists. Keep it or move it first.'; exit 1; }
    temp=\$(mktemp -d)
    trap 'rm -rf \"\$temp\"' EXIT
    curl -fsSL --retry 3 'https://dl.google.com/android/repository/commandlinetools-linux-15641748_latest.zip' -o \"\$temp/tools.zip\"
    echo \"63523a02a975a81102238566f2a16c057d52301e  \$temp/tools.zip\" | sha1sum -c -
    unzip -q \"\$temp/tools.zip\" -d \"\$temp\"
    mv \"\$temp/cmdline-tools\" latest
fi
" || die "Cannot set up the selected ARM64-compatible command-line tools (21.0)."
}

android_configure_host() {
    # Never overwrite a custom init script. Keep the previous AntiGem policy outside Gradle's script extensions.
    local init="$ROOTFS$GH/init.d/antigem-arm64.gradle"
    if [ -e "$init" ]; then
        grep -q '^// AntiGem (android-setup.sh sdk)' "$init" || die "Custom $GH/init.d/antigem-arm64.gradle found. Review it before migrating."
        if [ "$MIGRATE" != 1 ]; then
            grep -q 'ext.ndkVersion' "$init" && die "An old global NDK override needs explicit migration."
            return 0
        fi
        [ -e "$init.before-versions" ] || cp -p "$init" "$init.before-versions" || die "Cannot back up the old init script."
    fi
    inside "
set -e
# Gradle settings for every project in the container
mkdir -p $GH
$(declare -f android_write_gradle_settings)
android_write_gradle_settings '$GH/gradle.properties' '$MIGRATE' '$AAPT2'
mkdir -p $GH/init.d
cat > $GH/init.d/antigem-arm64.gradle.new <<'INIT'
// AntiGem (android-setup.sh sdk) v2. Keep the phone's ABI policy independent of each module's NDK.
if (System.getenv('ADEV_ALL_ABIS') != '1') {
    def qemu = new File('$QEMU')
    allprojects {
        // React Native's Hermes compiler (release builds) is a static x86-64 program: run it through Termux's qemu
        pluginManager.withPlugin('com.facebook.react') {
            if (!qemu.canExecute()) return
            def react = extensions.getByName('react')
            def root = react.root.get().asFile
            def f = ['node_modules/hermes-compiler/hermesc/linux64-bin/hermesc', 'node_modules/react-native/sdks/hermesc/linux64-bin/hermesc']
                .collect { new File(root, it) }.find { it.isFile() }
            if (f == null) return
            def head = new byte[4]
            f.withInputStream { it.read(head) }
            if (new String(head, 1, 3, 'US-ASCII') == 'ELF') {
                def real = new File(f.path + '.x86_64')
                real.delete()
                f.renameTo(real)
                f.text = '#!/bin/sh\n# AntiGem (android-setup.sh): the x86-64 hermesc through qemu\nexec ' + qemu.path + ' ' + real.path + ' \"\$@\"\n'
                f.setExecutable(true)
            }
            // without it React Native says: OS not recognized (it does not know Linux on arm64)
            react.hermesCommand.set(f.path)
        }
        ['com.android.application', 'com.android.library'].each { id ->
            pluginManager.withPlugin(id) {
                extensions.getByName('androidComponents').finalizeDsl { ext ->
                    ext.defaultConfig.ndk.abiFilters.clear()
                    ext.defaultConfig.ndk.abiFilters.add('arm64-v8a')
                }
            }
        }
    }
}
INIT
mv -f $GH/init.d/antigem-arm64.gradle.new $GH/init.d/antigem-arm64.gradle
if [ '$MIGRATE' != 1 ]; then
# A shell in the container (proot-distro login ubuntu) gets the same tools
cat > /etc/profile.d/antigem-android.sh <<'PROFILE'
export JAVA_HOME=$JAVA_HOME_IN
export ANDROID_HOME=$SDK ANDROID_SDK_ROOT=$SDK
# Add only installed components. Re-reading this profile must not duplicate entries.
for _ag_dir in $SDK/platform-tools $SDK/cmdline-tools/latest/bin $T/node/bin $T/flutter/bin $T/adev-bin $JAVA_HOME_IN/bin; do
    [ -d \"\$_ag_dir\" ] || continue
    case :\$PATH: in *:\"\$_ag_dir\":*) ;; *) PATH=\$_ag_dir:\$PATH ;; esac
done
unset _ag_dir
export PATH
PROFILE
fi
" || die "Cannot configure the Android tools in Ubuntu"
    give_user "$GH/gradle.properties" "$GH/init.d/antigem-arm64.gradle"
    if [ "$RUNTIME" = chroot ] && [ -n "$U" ]; then chown "$U" "$GH" "$GH/init.d"; fi
}

# sdkmanager prompts only for licenses required by this selected package. Never run --licenses globally.
android_install_one() {
    local id=$1 path=$2 channel=$CHANNEL
    # There is only one shared platform-tools path. Do not select its preview in a mixed-channel plan.
    [ "$id" != platform-tools ] || channel=0
    if [ "$REPAIR" != 1 ] && [ -f "$ROOTFS$SDK/$path/package.xml" ]; then
        say "$id already installed"
        return 0
    fi
    inside "set +o pipefail; yes | sdkmanager --sdk_root='$SDK' --channel=$channel --install '$id'" ||
        die "sdkmanager failed for $id"
    [ -f "$ROOTFS$SDK/$path/package.xml" ] || die "No package metadata after installing $id"
}

android_install_ndk() {
    local version=$1 major ndk="$SDK/ndk/$1"
    if [ "$REPAIR" != 1 ] && android_ndk_ready "$ROOTFS$ndk" && [ -e "$ROOTFS$ndk/.antigem-ready" ]; then
        say "NDK $version already prepared"
        return 0
    fi
    if [ "$DEB_ARCH" = arm64 ]; then
        case "$version" in
            27.*) major=18 ;;
            28.*) major=19 ;;
            29.*) major=21 ;;
            *) die "No verified Linux ARM64 toolchain for NDK $version" ;;
        esac
        ubuntu_install "clang-$major" "lld-$major" "llvm-$major" make python3
    fi
    android_install_one "ndk;$version" "ndk/$version"
    if [ "$DEB_ARCH" = arm64 ]; then
        inside "$(declare -f android_prepare_ndk)
android_prepare_ndk '$ndk' '/usr/lib/llvm-$major' '$major'" ||
            die "NDK $version is present but its ARM64 compiler check failed. Retry this version."
    fi
    android_ndk_ready "$ROOTFS$ndk" || die "NDK $version is incomplete"
    touch "$ROOTFS$ndk/.antigem-ready" || die "Cannot record NDK $version"
}

step_packages() {
    local -a packages=() jdks=() requested_jdks=()
    local id part version bootstrap=0 confirmed=0 accept=0 java_ready=0
    [ -n "$JAVA_HOME_IN" ] && java_ready=1
    local MIGRATE=0 REPAIR=0 CHANNEL=0
    for id in "$@"; do
        case "$id" in
            --confirm) confirmed=1 ;;
            --accept-licenses) accept=1 ;;
            --migrate) MIGRATE=1 ;;
            --repair) REPAIR=1 ;;
            --channel=[0-3]) CHANNEL=${id#*=} ;;
            *)
                android_valid_package "$id" || die "Invalid Android package ID"
                case "$id" in
                    'jdk;'*)
                        version=${id#*;}
                        [ "$version" -ge 17 ] && java_ready=1
                        [[ " ${requested_jdks[*]} " == *" $version "* ]] || requested_jdks+=("$version")
                        continue ;;
                    'cmdline-tools;21.0') bootstrap=1 ;;
                    'ndk;'*) if [ "$DEB_ARCH" = arm64 ] && [[ ! $id =~ ^ndk\;(27|28|29)\. ]]; then
                        die "NDK revision not verified for ARM64: $id"
                    fi ;;
                    'cmake;'*) if [ "$DEB_ARCH" = arm64 ] && [[ ! $id =~ ^cmake\;(3\.(2[0-9]|3[0-9])|4\.[0-9]+)\.[0-9]+$ ]]; then
                        die "No matching ARM64 CMake archive for $id"
                    fi ;;
                esac
                [[ " ${packages[*]} " == *" $id "* ]] || packages+=("$id")
                ;;
        esac
    done
    [ "$confirmed" = 1 ] || die "Review the package list and pass --confirm. No versions are preselected."
    [ "${#packages[@]}" -gt 0 ] || [ "${#requested_jdks[@]}" -gt 0 ] || [ "$MIGRATE" = 1 ] || die "No Android versions selected"
    for version in "${requested_jdks[@]}"; do
        if [ "$REPAIR" = 1 ] || ! android_java_home "$ROOTFS" "$DEB_ARCH" "$version" >/dev/null; then
            jdks+=("openjdk-$version-jdk-headless")
        fi
    done
    if [ "${#packages[@]}" -gt 0 ] && [ "$accept" != 1 ]; then die "Review the selected package licenses before using --accept-licenses."; fi
    if [ "${#packages[@]}" -eq 0 ] && [ "$MIGRATE" != 1 ]; then
        if [ "${#jdks[@]}" -gt 0 ]; then ubuntu_install "${jdks[@]}"; fi
        return 0
    fi
    [ "$java_ready" = 1 ] || die "Choose OpenJDK 17 or later for the Android SDK tools."
    if [ ! -f "$ROOTFS$SDK/cmdline-tools/latest/lib/sdkmanager-classpath.jar" ] && [ "$bootstrap" != 1 ]; then
        die "Include 'cmdline-tools;21.0' in the plan for this new SDK."
    fi
    if [ "$bootstrap" = 1 ] && [ -e "$ROOTFS$SDK/cmdline-tools/latest" ]; then
        local cli="$ROOTFS$SDK/cmdline-tools/latest"
        [ -x "$cli/bin/sdkmanager" ] && [ -f "$cli/lib/sdkmanager-classpath.jar" ] &&
            grep -qE '^Pkg\.Revision[[:space:]]*=[[:space:]]*21\.0[[:space:]]*$' "$cli/source.properties" ||
            die "A different or incomplete cmdline-tools/latest exists. Review it before setting up 21.0."
    fi
    local init="$ROOTFS$GH/init.d/antigem-arm64.gradle"
    if [ -e "$init" ]; then
        if [ "$bootstrap" = 1 ] || [ "$MIGRATE" = 1 ]; then
            grep -q '^// AntiGem (android-setup.sh sdk)' "$init" || die "Review the custom Gradle init script before migrating."
        fi
        if grep -q 'ext.ndkVersion' "$init" && [ "$MIGRATE" != 1 ]; then die "Review the old global NDK override, then confirm --migrate."; fi
    fi
    if [ "${#packages[@]}" -gt 0 ]; then need_in /usr/bin/curl base; fi
    if [ "${#jdks[@]}" -gt 0 ]; then
        ubuntu_install "${jdks[@]}"
        JAVA_HOME_IN=$(android_java_home "$ROOTFS" "$DEB_ARCH") || die "No compatible OpenJDK found."
    fi
    # A migration without Android packages should only change the reviewed Gradle policy.
    if [ "${#packages[@]}" -eq 0 ]; then
        android_configure_host
        return 0
    fi
    need_in "$JAVA_HOME_IN/bin/java" java
    IN_PATH=$JAVA_HOME_IN/bin:$IN_PATH
    # Google's aapt2 (in Gradle's maven) is x86_64 only. Termux builds it for arm64 and it runs in the container; in
    # the chroot Ubuntu's own arm64 build (package aapt) is used.
    if [ "$RUNTIME" = chroot ]; then
        [ -x "$AAPT2" ] || ubuntu_install aapt
        "$AAPT2" version >/dev/null 2>&1 || die "Ubuntu's aapt2 ($AAPT2) does not run"
    else
        [ -x "$AAPT2" ] || termux_install aapt2
        "$AAPT2" version >/dev/null 2>&1 || die "Termux's aapt2 does not run: try 'pkg upgrade' in the terminal"
    fi
    if [ "$bootstrap" = 1 ]; then android_bootstrap; fi
    if [ "$bootstrap" = 1 ] || [ "$MIGRATE" = 1 ]; then android_configure_host; fi

    for id in "${packages[@]}"; do
        part=${id%%;*}; version=${id#*;}
        say "Preparing $id"
        case "$part" in
            cmdline-tools) ;;
            ndk) android_install_ndk "$version" ;;
            cmake)
                android_install_one "$id" "cmake/$version"
                if [ "$DEB_ARCH" = arm64 ] && { [ "$REPAIR" = 1 ] || [ ! -f "$ROOTFS$SDK/cmake/$version/.antigem-cmake" ]; }; then
                    ubuntu_install ninja-build
                    inside "$(declare -f android_prepare_cmake)
android_prepare_cmake '$SDK/cmake/$version' '$version'" || die "CMake $version could not be prepared for ARM64."
                fi
                ;;
            platforms)
                android_install_one "$id" "platforms/$version"
                [ -f "$ROOTFS$SDK/platforms/$version/android.jar" ] || die "$id lacks android.jar"
                ;;
            build-tools)
                android_install_one "$id" "build-tools/$version"
                inside "ln -sfn '$AAPT2' '$SDK/build-tools/$version/aapt2' && '$SDK/build-tools/$version/aapt2' version" ||
                    die "Cannot prepare aapt2 for $id"
                if [ "$DEB_ARCH" = arm64 ]; then
                    # Google's Linux zipalign is x86-64. Adapt only the selected directory.
                    if ! inside "test -x '$ZIPALIGN'"; then ubuntu_install zipalign; fi
                    inside "test -x '$ZIPALIGN' && ln -sfn '$ZIPALIGN' '$SDK/build-tools/$version/zipalign'" ||
                        die "Cannot prepare Ubuntu zipalign for $id"
                fi
                ;;
            platform-tools)
                android_install_one "$id" platform-tools
                inside "if [ -e '$ADB' ]; then ln -sfn '$ADB' '$SDK/platform-tools/adb'; fi
if [ '$RUNTIME' = chroot ] && [ -e /usr/bin/fastboot ]; then ln -sfn /usr/bin/fastboot '$SDK/platform-tools/fastboot'; fi" ||
                    die "Cannot prepare the platform tools"
                ;;
        esac
        if [ "$RUNTIME" = chroot ] && [ -n "$U" ]; then
            chown "$U" "$SDK" "$SDK/$part"
            case "$part" in
                cmdline-tools|platform-tools) give_user "$SDK/$part" ;;
                *) give_user "$SDK/$part/$version" ;;
            esac
            give_user "$SDK/licenses"
        fi
        ok "$id"
    done
}

has_ready_ndk() {
    local dir
    for dir in "$ROOTFS$SDK/ndk/"*; do android_ndk_ready "$dir" && return 0; done
    return 1
}

step_flutter() {
    need_in /usr/bin/git base
    need_in "$SDK/cmdline-tools/latest/lib/sdkmanager-classpath.jar" sdk
    say "Installing Flutter (stable channel) in Ubuntu: about 1.5 GB with the Android engine files…"
    inside "
set -e
mkdir -p $T
git config --global --get-all safe.directory 2>/dev/null | grep -qx $T/flutter || git config --global --add safe.directory $T/flutter
if [ ! -x $T/flutter/bin/flutter ]; then
    rm -rf $T/flutter.part
    git clone --depth 1 --branch stable https://github.com/flutter/flutter.git $T/flutter.part
    mv $T/flutter.part $T/flutter
else
    cd $T/flutter && git fetch --depth 1 origin stable && git reset --hard FETCH_HEAD
fi
export FLUTTER_SUPPRESS_ANALYTICS=true
flutter --disable-analytics >/dev/null 2>&1 || true
dart --disable-analytics >/dev/null 2>&1 || true
flutter config --no-analytics --android-sdk $SDK --no-enable-web --no-enable-linux-desktop >/dev/null
flutter precache --android --no-ios --no-web --no-linux --no-windows --no-macos --no-fuchsia
flutter --version
" || die "Flutter install failed"
    write_flutter_wrapper
    # an update or precache brings fresh x86-64 gen_snapshot files: wrap them again
    [ -x "$QEMU" ] && [ -d "$ROOTFS/usr/x86_64-linux-gnu" ] && wrap_gen_snapshot
    if [ "$RUNTIME" = chroot ]; then
        # Flutter writes into its own folder (caches, engine files) when the user builds; their own Flutter settings
        give_user "$T/flutter" "$SDK"
        as_user /usr/bin/env "PATH=$IN_PATH" FLUTTER_SUPPRESS_ANALYTICS=true /bin/sh -c 'flutter --disable-analytics >/dev/null 2>&1;
            dart --disable-analytics >/dev/null 2>&1; flutter config --no-analytics --android-sdk "$1" --no-enable-web --no-enable-linux-desktop >/dev/null 2>&1; true' _ "$SDK"
    fi
    ok "Flutter installed in $T/flutter"
}

# Flutter's release / profile compiler (gen_snapshot) exists only as an x86-64 Linux program (engine/<target>/linux-x64),
# while Flutter on an arm64 host looks for engine/<target>/linux-arm64/gen_snapshot. Those are small wrappers that
# run the x86-64 program with Termux's qemu-user (qemu-x86_64 11; Ubuntu 24.04's qemu 8.2 crashes under proot) and
# Ubuntu's x86-64 C library (libc6-amd64-cross). Flutter's files stay as they are.
wrap_gen_snapshot() {
    inside "
for x in $T/flutter/bin/cache/artifacts/engine/*/linux-x64/gen_snapshot; do
    [ -f \"\$x\" ] || continue
    # an older setup renamed the binary: put it back
    if [ -f \"\$x.x86_64\" ]; then mv -f \"\$x.x86_64\" \"\$x\"; fi
    d=\"\$(dirname \"\$(dirname \"\$x\")\")/linux-arm64\"
    [ -e \"\$d/gen_snapshot\" ] && ! grep -q AntiGem \"\$d/gen_snapshot\" 2>/dev/null && continue   # a real arm64 build: keep it
    mkdir -p \"\$d\"
    printf '#!/bin/sh\\n# AntiGem (android-setup.sh flutter-release): the x86-64 gen_snapshot through qemu\\nexec $QEMU -L /usr/x86_64-linux-gnu %s \"\$@\"\\n' \"\$x\" > \"\$d/gen_snapshot\"
    chmod 755 \"\$d/gen_snapshot\"
    echo \"wrapped \${d#$T/flutter/bin/cache/artifacts/engine/}/gen_snapshot\"
done
"
}

step_flutter_release() {
    need_in $T/flutter/bin/cache/dart-sdk/bin/dart flutter
    if [ "$RUNTIME" = chroot ]; then
        # no proot here, so Ubuntu's own qemu-user runs it (it crashes only under proot)
        say "Installing qemu-user and the x86-64 C library (Ubuntu), for Flutter release and profile builds…"
        ubuntu_install qemu-user libc6-amd64-cross
    else
        say "Installing qemu (Termux) and the x86-64 C library (Ubuntu), for Flutter release and profile builds…"
        termux_install qemu-user-x86-64
        ubuntu_install libc6-amd64-cross
    fi
    wrap_gen_snapshot
    give_user "$T/flutter"
    inside "$T/flutter/bin/cache/artifacts/engine/android-arm64-release/linux-arm64/gen_snapshot --version 2>&1 | head -1" \
        || die "gen_snapshot does not run under qemu"
    ok "Flutter release builds work (gen_snapshot runs through qemu: a few minutes per build)"
}

# $T/adev-bin/flutter: Flutter for this phone. 'flutter build apk|appbundle|aar' builds arm64 only
# (Flutter's default is arm, arm64 and x64: three Dart compiles); ADEV_ALL_ABIS=1 or an explicit
# --target-platform keeps Flutter's own choice.
write_flutter_wrapper() {
    inside "
mkdir -p $T/adev-bin
cat > $T/adev-bin/flutter <<'WRAP'
#!/bin/bash
# AntiGem (android-setup.sh flutter): Android builds on the phone are arm64-v8a only. ADEV_ALL_ABIS=1 turns it off.
real=$T/flutter/bin/flutter
if [ \"\${ADEV_ALL_ABIS:-}\" != 1 ] && [ \"\${1:-}\" = build ]; then
    case \"\${2:-}\" in
        apk|appbundle|aar)
            case \" \$* \" in *' --target-platform'*) ;; *) exec \"\$real\" \"\$@\" --target-platform android-arm64 ;; esac ;;
    esac
fi
exec \"\$real\" \"\$@\"
WRAP
chmod 755 $T/adev-bin/flutter
"
}

step_node() {
    need_in /usr/bin/curl base
    say "Installing Node.js $NODE_MAJOR with nvm $NVM_VERSION in Ubuntu (the same Node.js REA uses)…"
    inside "
set -e
export NVM_DIR=$NVM_HOME
if [ ! -s \"\$NVM_DIR/nvm.sh\" ]; then
    # the nvm installer creates only its default folder (~/.nvm): the chroot folder /opt/antigem/nvm must exist first
    mkdir -p \"\$NVM_DIR\"
    curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh | PROFILE=/dev/null bash
fi
. \"\$NVM_DIR/nvm.sh\"
nvm install $NODE_MAJOR --no-progress
nvm alias default $NODE_MAJOR >/dev/null
mkdir -p $T
ln -sfnr \"\$(dirname \"\$(dirname \"\$(nvm which $NODE_MAJOR)\")\")\" $T/node
echo \"node \$($T/node/bin/node -v), npm \$($T/node/bin/npm -v)\"
" || die "Node.js install failed"
    # React Native release builds run the x86-64 hermesc through qemu (the Gradle init script wraps it)
    if [ "$RUNTIME" = chroot ]; then
        [ -x "$QEMU" ] || ubuntu_install qemu-user
    else
        [ -x "$QEMU" ] || termux_install qemu-user-x86-64
    fi
    ok "Node.js installed"
}

step_launcher() {
    say "Installing the adev and adev-new commands…"
    mkdir -p "$SHARE" || die "Cannot create $SHARE"
    if [ "$HERE" != "$SHARE" ]; then
        for f in $FILES; do [ -f "$HERE/$f" ] && cp -f "$HERE/$f" "$SHARE/$f"; done
    fi
    if [ "$RUNTIME" = chroot ]; then
        # the chroot's adev runs the command right here; adev-new is the same script with Ubuntu's bash
        for f in adev-chroot adev-new; do [ -f "$SHARE/$f" ] || die "$SHARE/$f is missing (get the setup files again)"; done
        chmod 755 "$SHARE"
        chmod 644 "$SHARE/android-toolchain.sh" || die "Missing shared tool helpers."
        install -m 755 "$SHARE/adev-chroot" "$BIN/adev" || die "Cannot write $BIN/adev"
        sed '1s|^#!.*|#!/bin/bash|' "$SHARE/adev-new" > "$BIN/adev-new.tmp" && chmod 755 "$BIN/adev-new.tmp" && mv -f "$BIN/adev-new.tmp" "$BIN/adev-new" \
            || die "Cannot write $BIN/adev-new"
        ok "adev and adev-new installed in $BIN"
        return 0
    fi
    for f in adev adev-new; do [ -f "$SHARE/$f" ] || die "$SHARE/$f is missing (run this script from its own folder)"; done
    chmod 755 "$SHARE/adev" "$SHARE/adev-new" "$SHARE/android-setup.sh" 2>/dev/null
    ln -sf "$SHARE/adev" "$BIN/adev"
    ln -sf "$SHARE/adev-new" "$BIN/adev-new"
    ok "adev and adev-new installed in $BIN"
}

step_adb() {
    if [ "$RUNTIME" = chroot ]; then
        say "Installing adb and fastboot (Ubuntu's packages) to install and debug apps on this phone…"
        ubuntu_install adb fastboot
        if [ -d "$SDK/platform-tools" ]; then
            ln -sf /usr/bin/adb "$SDK/platform-tools/adb"
            ln -sf /usr/bin/fastboot "$SDK/platform-tools/fastboot"
        fi
        ok "adb and fastboot installed (no sudo needed). Connect adb to this phone in AntiGem Settings → ADB Connect."
        return 0
    fi
    say "Installing adb (Termux android-tools) to install and debug apps on this phone…"
    termux_install android-tools
    [ -d "$ROOTFS$SDK/platform-tools" ] && ln -sf "$ADB" "$ROOTFS$SDK/platform-tools/adb"
    ok "adb installed. Connect it to this phone in AntiGem Settings → ADB Connect."
}

step_doctor() {
    need_container
    inside "
echo \"java:      \$(java -version 2>&1 | head -1)\"
echo \"sdk:       \$(ls $SDK/platforms 2>/dev/null | tr '\n' ' ') · build-tools \$(ls $SDK/build-tools 2>/dev/null | tr '\n' ' ')\"
echo \"aapt2:     \$($AAPT2 version 2>&1 | head -1)\"
echo \"adb:       \$([ -x $SDK/platform-tools/adb ] && $SDK/platform-tools/adb version 2>/dev/null | head -1 || echo missing)\"
echo \"fastboot:  \$(command -v fastboot >/dev/null && fastboot --version 2>/dev/null | head -1 || echo missing)\"
echo \"node:      \$(node -v 2>/dev/null || echo missing)\"
echo \"flutter:   \$(flutter --version 2>/dev/null | head -1 || echo missing)\"
echo \"cmake:     \$(cmake --version 2>/dev/null | head -1 || echo missing)\"
grep -E '^(android\.aapt2FromMavenOverride|android\.builder\.sdkDownload)=' $GH/gradle.properties 2>/dev/null
"
    return 0
}

# gradle-dist [project dir|version] [--mirror BASE_URL]: puts a project's Gradle distribution in the wrapper's cache.
# For when the wrapper's own download fails (GitHub, where services.gradle.org redirects, sometimes answers 5xx):
# curl retries with back-off, and a mirror can be given. The zip must match Gradle's official SHA-256 either way.
step_gradle_dist() {
    local arg="${1:-$PWD}" mirror="" props url version sum
    [ "${2:-}" = --mirror ] && mirror="${3:-}"
    [ "${1:-}" = --mirror ] && { mirror="${2:-}"; arg="$PWD"; }
    need_in /usr/bin/python3 base
    if [ -d "$arg" ]; then
        props="$arg/gradle/wrapper/gradle-wrapper.properties"
        [ -f "$props" ] || props="$arg/android/gradle/wrapper/gradle-wrapper.properties"
        [ -f "$props" ] || die "No gradle/wrapper/gradle-wrapper.properties in $arg"
        url=$(grep -E '^distributionUrl=' "$props" | cut -d= -f2- | sed 's/\\:/:/g; s/\\//g')
    else
        url="https://services.gradle.org/distributions/gradle-$arg-bin.zip"
    fi
    version=$(printf '%s' "$url" | grep -oE 'gradle-[0-9][0-9.a-z-]*-(bin|all)' | head -1)
    [ -n "$version" ] || die "Cannot read the Gradle version from $url"
    say "Gradle distribution $version ($url)"
    sum=$(curl -fsSL --retry 5 --retry-all-errors "https://services.gradle.org/distributions/$version.zip.sha256" 2>/dev/null)
    [ ${#sum} -eq 64 ] || die "Could not read Gradle's official checksum for $version (network?)"
    inside "
set -e
h=\$(python3 - '$url' <<'PY'
import hashlib, sys
n = int.from_bytes(hashlib.md5(sys.argv[1].encode()).digest(), 'big')
d = '0123456789abcdefghijklmnopqrstuvwxyz'; out = ''
while n: n, r = divmod(n, 36); out = d[r] + out
print(out or '0')
PY
)
dir=$GH/wrapper/dists/$version/\$h
mkdir -p \$dir
if [ -f \$dir/$version.zip.ok ]; then echo 'Already installed'; exit 0; fi
src='$url'
[ -n '$mirror' ] && src='${mirror%/}/$version.zip'
echo \"Downloading \$src\"
curl -fL --retry 8 --retry-all-errors --retry-delay 10 -sS -o \$dir/$version.zip.part \"\$src\"
echo '$sum  '\$dir/$version.zip.part | sha256sum -c --status || { rm -f \$dir/$version.zip.part; echo 'Checksum does not match Gradle official one'; exit 1; }
mv \$dir/$version.zip.part \$dir/$version.zip
echo \"Saved in \$dir (checksum OK)\"
" || die "Could not get $version"
    give_user "$GH"
    ok "$version is in the wrapper's cache: the next build uses it"
}

# test <compose|flutter|rn>: creates ~/AndroidProjects/hello-<kind> once and builds its debug APK
step_test() {
    [ "${2:-}" = --confirm-build ] || die "Review the test project and its Gradle and dependency downloads first. Then pass --confirm-build."
    local kind="${1:-}" dir apk
    [ -x "$BIN/adev-new" ] || die "Needs the 'launcher' step first."
    dir="$PROJECTS/hello-$kind"
    case "$kind" in
        compose) need_in "$SDK/cmdline-tools/latest/lib/sdkmanager-classpath.jar" sdk; apk="$dir/app/build/outputs/apk/debug/app-debug.apk" ;;
        flutter) need_in $T/flutter/bin/cache/dart-sdk/bin/dart flutter; apk="$dir/build/app/outputs/flutter-apk/app-debug.apk" ;;
        rn) need_in $T/node/bin/node node; has_ready_ndk || die "Select the NDK required by this project first."; apk="$dir/android/app/build/outputs/apk/debug/app-debug.apk" ;;
        *) die "test needs compose, flutter or rn" ;;
    esac
    if [ "$kind" = compose ]; then
        if [ ! -f "$ROOTFS$SDK/platforms/android-37.0/android.jar" ] && [ ! -f "$ROOTFS$SDK/platforms/android-37/android.jar" ]; then
            die "Compose template needs Android 37. Select its platform first."
        fi
        [ -f "$ROOTFS$SDK/build-tools/36.0.0/package.xml" ] || die "Select build-tools;36.0.0 for the Compose template first."
    fi
    # in the chroot the project and the build belong to the user, like their own builds
    as_user mkdir -p "$PROJECTS"
    if [ ! -e "$dir" ]; then
        (cd "$PROJECTS" && as_user "$BIN/adev-new" "$kind" "$dir") || die "Could not create the $kind test project"
    fi
    # A test build may fetch its own Gradle distribution after confirmation. It may never silently provision SDK packages.
    (step_gradle_dist "$dir") || say "Could not fetch Gradle ahead; the build tries itself."
    say "Building $dir (the first build downloads Gradle and libraries: several minutes)…"
    case "$kind" in
        compose) (cd "$dir" && as_user "$BIN/adev" ./gradlew assembleDebug --console=plain -Pandroid.builder.sdkDownload=false) ;;
        flutter) (cd "$dir" && as_user "$BIN/adev" flutter build apk --debug) ;;
        rn) (cd "$dir/android" && as_user "$BIN/adev" ./gradlew assembleDebug --console=plain -Pandroid.builder.sdkDownload=false) ;;
    esac || die "The $kind test build failed (see above)"
    [ -f "$apk" ] || die "The build finished but $apk is missing"
    ok "Built $apk ($(du -h "$apk" | cut -f1))"
}

installed() { [ -e "$1" ] && echo yes || echo no; }
step_status() {
    echo "container=$(installed "$ROOTFS/usr/bin/apt-get")"
    echo "base=$( [ -e "$ROOTFS/usr/bin/git" ] && [ -e "$ROOTFS/usr/bin/zip" ] && echo yes || echo no)"
    echo "java=$( [ -n "$JAVA_HOME_IN" ] && echo yes || echo no)"
    echo "sdk=$( [ -e "$ROOTFS$SDK/cmdline-tools/latest/lib/sdkmanager-classpath.jar" ] && ls -d "$ROOTFS$SDK"/platforms/android-* >/dev/null 2>&1 && [ -x "$AAPT2" ] && echo yes || echo no)"
    echo "launcher=$(installed "$BIN/adev")"
    echo "flutter=$(installed "$ROOTFS$T/flutter/bin/cache/dart-sdk/bin/dart")"
    echo "flutter-release=$( [ -e "$ROOTFS$T/flutter/bin/cache/artifacts/engine/android-arm64-release/linux-arm64/gen_snapshot" ] && [ -x "$QEMU" ] && echo yes || echo no)"
    echo "node=$(installed "$ROOTFS$T/node/bin/node")"
    echo "ndk=$(has_ready_ndk && echo yes || echo no)"
    echo "package_api=2"
    local group path
    for group in platforms build-tools ndk cmake; do
        for path in "$ROOTFS$SDK/$group/"*; do
            [ -f "$path/package.xml" ] || continue
            android_valid_package "$group;${path##*/}" && echo "package.$group.${path##*/}=installed"
        done
    done
    if [ "$RUNTIME" = chroot ]; then
        echo "adb=$( [ -e /usr/bin/adb ] && [ -e /usr/bin/fastboot ] && echo yes || echo no)"
    else
        echo "adb=$(installed "$ADB")"
    fi
    # versions and where things are, for the app (it cannot read the chroot's files itself)
    echo "os=$(grep -m1 '^PRETTY_NAME=' "$ROOTFS/etc/os-release" 2>/dev/null | cut -d'"' -f2)"
    echo "projects=$PROJECTS"
    echo "flutter_version=$(sed -n 's/^ *"frameworkVersion": *"\([^"]*\)".*/\1/p' "$ROOTFS$T/flutter/bin/cache/flutter.version.json" 2>/dev/null | head -1)"
    echo "node_version=$(basename "$(readlink -f "$ROOTFS$T/node" 2>/dev/null)" 2>/dev/null | grep '^v' || true)"
    echo "platforms=$(ls "$ROOTFS$SDK/platforms" 2>/dev/null | tr '\n' ' ')"
    local k a
    for k in compose flutter rn; do
        case $k in
            compose) a="$PROJECTS/hello-compose/app/build/outputs/apk/debug/app-debug.apk" ;;
            flutter) a="$PROJECTS/hello-flutter/build/app/outputs/flutter-apk/app-debug.apk" ;;
            rn) a="$PROJECTS/hello-rn/android/app/build/outputs/apk/debug/app-debug.apk" ;;
        esac
        [ -f "$a" ] && echo "apk_$k=$a"
    done
    return 0
}

step_uninstall_flutter() {
    say "Removing Flutter and its caches…"
    local uh=/root
    [ "$RUNTIME" = chroot ] && uh="$UH"
    has_container && inside "rm -rf $T/flutter $T/adev-bin $uh/.pub-cache $uh/.flutter $uh/.dart-tool $uh/.config/flutter"
    ok "Flutter removed"
}

step_uninstall() {
    say "Removing the Android SDK, Flutter, the Gradle cache and the adev commands (the container, Java and Node.js stay)…"
    if [ "$RUNTIME" = chroot ]; then
        # the user's ~/.android stays: adb's pairing keys live there
        inside "rm -rf $SDK $T/flutter $T/adev-bin $UH/.pub-cache $UH/.flutter $UH/.dart-tool $UH/.config/flutter $GH /etc/profile.d/antigem-android.sh; true"
    elif has_container; then
        inside "rm -rf $SDK $T/flutter $T/adev-bin /root/.pub-cache /root/.flutter $GH /root/.android /etc/profile.d/antigem-android.sh; true"
    fi
    rm -f "$BIN/adev" "$BIN/adev-new"
    rm -rf "$SHARE"
    if [ "$RUNTIME" = chroot ]; then
        ok "Android development tools removed. Your projects are untouched; Java, Node.js, adb and fastboot stay in the chroot."
    else
        ok "Android development tools removed. Your projects are untouched. To delete the whole container: proot-distro remove $C"
    fi
}

step_clean_cache() {
    say "Deleting Gradle's caches and downloaded Gradle versions (they come back on the next build)…"
    has_container && inside "rm -rf $GH/caches $GH/wrapper/dists $GH/daemon $GH/native; du -sh $GH 2>/dev/null"
    ok "Gradle cache cleaned"
}

usage() {
    cat <<EOF
AntiGem Android development setup. In AntiGem's terminal the tools run in the proot-distro container '$C'
($IMAGE), shared with REA; in AntiGem's Ubuntu chroot they run in the chroot itself (tools and the SDK in
/opt/antigem, adev and adev-new in /usr/local/bin, Ubuntu's arm64 aapt2, adb, fastboot and qemu-user).

Usage: bash android-setup.sh STEP [STEP...]
       sudo env ANTIGEM_RUNTIME=chroot bash android-setup.sh STEP [STEP...]   (in the Ubuntu chroot; AntiGem's Settings →
                                                                         Android Development does this for you)

Versioned packages (review the IDs and licenses first)
  packages --confirm --accept-licenses [--migrate] [--repair] [--channel=0] 'platforms;android-36' 'build-tools;36.0.0'
  Select 'cmdline-tools;21.0' for a new SDK. Include 'platform-tools' if needed.
  Add one or more 'ndk;VERSION' and 'cmake;VERSION' packages. No version is selected by default.
  Include 'jdk;17' or 'jdk;21' for the Android SDK tools. A JDK-only plan needs only --confirm.
  --migrate backs up AntiGem's old Gradle init script and removes its global NDK override.

Steps (each can be rerun to repair or update)
  container   proot-distro and the Ubuntu 24.04 container (in the Ubuntu chroot: nothing to install)
  base        curl, git, zip, unzip, xz, Python in Ubuntu
  launcher    the adev (run a command with the tools) and adev-new (new project) commands
  flutter     Flutter stable + its Android engine files
  flutter-release  qemu-user (Termux's; in the chroot Ubuntu's) + Ubuntu's x86-64 C library: Flutter release / profile builds (gen_snapshot is
              x86-64 only; it runs emulated, a few minutes per build)
  node        Node.js $NODE_MAJOR through nvm (React Native, Expo)
  adb         adb in Termux (in the chroot: Ubuntu's adb and fastboot, no sudo needed), to install apps on this phone

Other
  gradle-dist [DIR|VERSION] [--mirror URL]   fetch a project's Gradle zip into the wrapper cache (when the
                   wrapper's download fails); a mirror's zip must match Gradle's official checksum
  test KIND --confirm-build    create ~/AndroidProjects/hello-KIND once and build it (KIND: compose, flutter, rn)
  doctor           versions of every tool
  status           what is installed (key=yes|no)
  clean-cache      delete Gradle's caches (frees space; the next build downloads again)
  uninstall-flutter  remove Flutter only
  uninstall        remove the SDK, Flutter, Gradle's files and adev (keeps the container, Java, Node.js)
EOF
}

run_step() {
    case "$1" in
        container|base|flutter|node|launcher|adb|doctor|status|uninstall) "step_$1" ;;
        kotlin|flutter-all|rn|all|java|sdk|ndk) die "Choose explicit versions using packages. Run bash android-setup.sh help." ;;
        flutter-release) step_flutter_release ;;
        clean-cache) step_clean_cache ;;
        uninstall-flutter) step_uninstall_flutter ;;
        help|-h|--help) usage ;;
        *) usage; die "Unknown step: $1" ;;
    esac
}

[ $# -gt 0 ] || { usage; exit 0; }
if [ "$1" = packages ]; then shift; step_packages "$@"; exit $?; fi
if [ "$1" = test ]; then step_test "${2:-}" "${3:-}"; exit $?; fi
if [ "$1" = gradle-dist ]; then shift; step_gradle_dist "$@"; exit $?; fi
for step in "$@"; do run_step "$step" || exit $?; done
