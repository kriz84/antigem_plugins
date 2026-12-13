#!/bin/bash
# Non-root, offline regression tests. Stub all external package operations.
set -euo pipefail
scripts="$(cd "$(dirname "$0")/../skills/android-dev/scripts" && pwd)"
source "$scripts/android-toolchain.sh"
if grep -Eq 'flutter doctor --android-licenses|sdkmanager --licenses' "$scripts/android-setup.sh"; then
    echo "Setup must limit license acceptance to explicitly selected packages" >&2
    exit 1
fi
# Import the production functions only. Never invoke the dispatcher or proot.
source <(sed -n '/^android_bootstrap() {/,/^step_flutter() {/ { /^step_flutter() {/!p; }' "$scripts/android-setup.sh")
source <(sed -n '/^step_test() {/,/^installed() {/ { /^installed() {/!p; }' "$scripts/android-setup.sh")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
SDK="$tmp/sdk"
GH="$tmp/gradle"
AAPT2=/bin/true
ZIPALIGN="$tmp/zipalign"
ADB="$tmp/adb"
QEMU="$tmp/qemu"
T="$tmp/tools"
ROOTFS=""
IN_PATH=/bin
U=""
RUNTIME=chroot
DEB_ARCH=arm64
JAVA_HOME_IN=/fake/jdk
events="$tmp/events"
init="$GH/init.d/antigem-arm64.gradle"
mkdir -p "$GH/init.d" "$tmp/profile.d" "$tmp/bin"
touch "$events"
die() { echo "$*" >&2; exit 1; }
say() { :; }
ok() { :; }
give_user() { :; }
need_in() { :; }
ubuntu_install() {
    echo "apt $*" >> "$events"
    if [ "$*" = zipalign ]; then ln -s /bin/true "$ZIPALIGN"; fi
}
inside() {
    local script="$1"
    bash -n -c "$script" || die "Invalid shell"
    case "$script" in
        *'sdkmanager --sdk_root='*|*'android_write_gradle_settings '*|'test -x '*|'ln -sfn '*|'if [ -e '*)
            # Replace /etc only in the generated profile path. Run no actual package commands.
            PATH="$tmp/bin:/usr/bin:/bin" bash -c "${script//\/etc\/profile.d/$tmp\/profile.d}" ;;
        *'android_prepare_ndk '*|*'android_prepare_cmake '*) return 0 ;;
        *) die "Unmocked command" ;;
    esac
}
export events SDK
cat > "$tmp/bin/sdkmanager" <<'STUB'
#!/bin/bash
set -eu
[ "$#" = 4 ] && [ "$1" = "--sdk_root=$SDK" ] && [ "$3" = --install ] || exit 23
echo "$2 $4" >> "$events"
if [[ "$4" == "${FAIL_ID:-}" ]]; then exit 31; fi
dir="$SDK/${4/;/\/}"
mkdir -p "$dir"
touch "$dir/package.xml"
case "$4" in
    platforms*) touch "$dir/android.jar" ;;
    ndk*) touch "$dir/source.properties" ;;
esac
STUB
chmod +x "$tmp/bin/sdkmanager"
android_ndk_ready() { [ -f "$1/source.properties" ]; }
reject() {
    local before
    before=$(wc -l < "$events")
    if ( "$@" ) >"$tmp/error" 2>&1; then die "Expected rejection: $*"; fi
    [ "$before" = "$(wc -l < "$events")" ] || die "Side effects before validation: $*"
}
plan() { step_packages --confirm --accept-licenses "$@"; }

reject step_packages
reject plan
reject step_packages 'jdk;17'
reject step_packages --accept-licenses 'platform-tools'
reject step_packages --confirm 'ndk;27.1.12297006'
reject plan 'platforms;android-37.1' # no bootstrap
reject step_test compose
for invalid in 'ndk;27.1.1;exit' 'build-tools;36.0.0 ' 'cmake;3.22.1/../bin' 'platforms;android-3..' \
    'ndk;30.0.0' 'jdk;17.0' 'cmdline-tools;latest' '--channel=4' 'cmake;3.18.1' 'sdk'; do
    reject plan 'cmdline-tools;21.0' 'platforms;android-36' "$invalid"
done

mkdir -p "$tmp/ubuntu/usr/lib/jvm/java-17-openjdk-arm64/bin"
ln -s /bin/true "$tmp/ubuntu/usr/lib/jvm/java-17-openjdk-arm64/bin/javac"
[ "$(android_java_home "$tmp/ubuntu" arm64)" = /usr/lib/jvm/java-17-openjdk-arm64 ]
reject android_java_home "$tmp/ubuntu" arm64 21
reject android_java_home "$tmp/ubuntu" arm64 '../17'
( ROOTFS="$tmp/ubuntu"; step_packages --confirm 'jdk;17' )
[ ! -s "$events" ]
( ROOTFS="$tmp/ubuntu"; step_packages --confirm 'jdk;8' 'jdk;11' 'jdk;8' )
grep -Fxq 'apt openjdk-8-jdk-headless openjdk-11-jdk-headless' "$events"

mkdir -p "$SDK/cmdline-tools/latest/lib"
touch "$SDK/cmdline-tools/latest/lib/sdkmanager-classpath.jar"
mkdir -p "$SDK/cmdline-tools/latest/bin"
ln -s /bin/true "$SDK/cmdline-tools/latest/bin/sdkmanager"
echo 'Pkg.Revision=19.0' > "$SDK/cmdline-tools/latest/source.properties"
reject plan 'jdk;17' 'cmdline-tools;21.0'
grep -q 'different or incomplete' "$tmp/error"
echo 'Pkg.Revision=21.0' > "$SDK/cmdline-tools/latest/source.properties"
# A first bootstrap may find custom Gradle settings even when there is no AntiGem init script.
(
    GH="$tmp/with-settings"
    mkdir "$GH"
    printf '%s\n' 'android.aapt2FromMavenOverride=/local/android/aapt2' 'org.gradle.workers.max = 2' \
        'org.gradle.jvmargs: -Xmx1g' 'android.builder.sdkDownload: true' 'my.setting=keep' > "$GH/gradle.properties"
    chmod 600 "$GH/gradle.properties"
    MIGRATE=0
    android_configure_host
    props="$GH/gradle.properties"
    grep -Fxq 'android.aapt2FromMavenOverride=/local/android/aapt2' "$props"
    grep -Fxq 'org.gradle.workers.max = 2' "$props"
    grep -Fxq 'org.gradle.jvmargs: -Xmx1g' "$props"
    grep -Fxq 'org.gradle.vfs.watch=false' "$props"
    grep -Fxq 'my.setting=keep' "$props"
    [ "$(grep -c '^org.gradle.jvmargs' "$props")" = 1 ]
    [ "$(grep -F 'android.builder.sdkDownload' "$props")" = android.builder.sdkDownload=false ]
    [ "$(stat -c %a "$props")" = 600 ]
    android_write_gradle_settings "$GH/new.properties" 0 /usr/bin/aapt2
    grep -Fxq 'android.aapt2FromMavenOverride=/usr/bin/aapt2' "$GH/new.properties"
    ln -s "$props" "$GH/link"
    reject android_write_gradle_settings "$GH/link" 0 /usr/bin/aapt2
    [ -L "$GH/link" ]
    mkdir -p "$T/node/bin" "$SDK/platform-tools"
    (
        export PATH=/usr/bin:/bin
        . "$tmp/profile.d/antigem-android.sh"
        . "$tmp/profile.d/antigem-android.sh"
        [ "$PATH" = "$T/node/bin:$SDK/cmdline-tools/latest/bin:$SDK/platform-tools:/usr/bin:/bin" ]
    )
    rm "$tmp/profile.d/antigem-android.sh"
)
echo 'ext.ndkVersion = custom' > "$init"
reject plan --migrate 'platforms;android-36'
printf '%s\n' '// AntiGem (android-setup.sh sdk)' 'ext.ndkVersion = global' > "$init"
printf '%s\n' 'android.builder.sdkDownload = true' 'androidXbuilderXsdkDownload=keep' 'org.gradle.workers.max=2' > "$GH/gradle.properties"
reject plan 'platforms;android-36'
: > "$events"
( AAPT2="$tmp/unavailable"; step_packages --confirm --migrate )
[ ! -s "$events" ] || die "Migration installed an extra host package"
grep -q 'ext.ndkVersion = global' "$init.before-versions"
! grep -q 'ext.ndkVersion' "$init" || die "Global NDK override retained"
grep -q 'abiFilters' "$init"
grep -Fxq 'org.gradle.workers.max=2' "$GH/gradle.properties"
grep -Fxq 'androidXbuilderXsdkDownload=keep' "$GH/gradle.properties"
[ "$(grep -F 'android.builder.sdkDownload' "$GH/gradle.properties")" = android.builder.sdkDownload=false ]
grep -Fxq 'org.gradle.java.installations.auto-download=false' "$GH/gradle.properties"
# Run both launchers against isolated JDK paths, without chroot or proot.
prefix="$tmp/termux"
root="$prefix/var/lib/proot-distro/containers/ubuntu/rootfs"
mkdir -p "$prefix/share/antigem-android" "$prefix/bin" "$root"
cp "$scripts/android-toolchain.sh" "$prefix/share/antigem-android/"
cp -a "$tmp/ubuntu/usr" "$root/"
sed -e "s|/data/data/com.termux/files/usr|$prefix|g" -e "s|HOME=/root|HOME=$tmp/launch-home|g" "$scripts/adev" > "$tmp/adev"
sed -e "s|/opt/antigem/android-sdk|$SDK|g" -e "s|/opt/antigem/share|$prefix/share|g" \
    -e "s|android_java_home \"\"|android_java_home \"$root\"|g" "$scripts/adev-chroot" > "$tmp/adev-chroot"
case "$(uname -m)" in x86_64) mv "$root/usr/lib/jvm/java-17-openjdk-arm64" "$root/usr/lib/jvm/java-17-openjdk-amd64" ;; esac
cat > "$prefix/bin/proot-distro" <<'STUB'
#!/bin/bash
set -eu
while [ "$1" != -- ]; do shift; done
shift
exec "$@"
STUB
chmod +x "$prefix/bin/proot-distro"
mkdir -p "$tmp/launch-home"
printf '%s\n' '# AntiGem build environment v1' 'export CMAKE_HOME=/test/kit JAVA_HOME=/test/other' > "$tmp/launch-home/.antigem-build-env.sh"
for launcher in adev adev-chroot; do
    export HOME="$tmp/launch-home"
    vars=$(ADEV_CONTAINER=ubuntu ADEV_JAVA_VERSION=17 GRADLE_OPTS=-Dexample=yes bash "$tmp/$launcher" \
        printenv ORG_GRADLE_PROJECT_android.builder.sdkDownload GRADLE_OPTS JAVA_HOME CMAKE_HOME)
    grep -Fxq 'false' <<< "$vars"
    grep -Fxq -- '-Dexample=yes -Dorg.gradle.java.installations.auto-download=false' <<< "$vars"
    grep -q '^/usr/lib/jvm/java-17-openjdk-' <<< "$vars"
    grep -Fxq /test/kit <<< "$vars"
    [ "$(ADEV_CONTAINER=ubuntu bash "$tmp/$launcher" 'echo "$JAVA_HOME"')" = /test/other ]
    [ "$(ADEV_CONTAINER=ubuntu bash "$tmp/$launcher" printf '%s' 'literal $HOME')" = 'literal $HOME' ]
    if ADEV_CONTAINER=ubuntu ADEV_JAVA_VERSION=21 bash "$tmp/$launcher" 'exit 0' 2>/dev/null; then
        die "Accepted missing JDK"
    fi
done
[ ! -e "$tmp/profile.d/antigem-android.sh" ]

: > "$events"
packages=('platforms;android-36' 'platforms;android-37.1' 'build-tools;36.0.0' 'ndk;27.1.12297006' 'ndk;28.2.13676358' 'ndk;29.0.14206865')
plan "${packages[@]}" 'platforms;android-36'
[ "$(grep -c '^--channel=0 ' "$events")" = 6 ]
grep -Fxq 'apt clang-18 lld-18 llvm-18 make python3' "$events"
grep -Fxq 'apt clang-19 lld-19 llvm-19 make python3' "$events"
grep -Fxq 'apt clang-21 lld-21 llvm-21 make python3' "$events"
[ "$(readlink "$SDK/build-tools/36.0.0/aapt2")" = /bin/true ]
grep -Fxq 'apt zipalign' "$events"
[ "$(readlink "$SDK/build-tools/36.0.0/zipalign")" = "$ZIPALIGN" ]
# Repair an existing foreign binary even if sdkmanager already considers the package installed.
rm "$SDK/build-tools/36.0.0/zipalign"
echo foreign > "$SDK/build-tools/36.0.0/zipalign"
plan 'build-tools;36.0.0'
[ "$(readlink "$SDK/build-tools/36.0.0/zipalign")" = "$ZIPALIGN" ]
( DEB_ARCH=amd64; plan 'build-tools;35.0.0' )
[ ! -e "$SDK/build-tools/35.0.0/zipalign" ]
: > "$events"
plan "${packages[@]}"
[ ! -s "$events" ] || die "Downloaded an installed revision"
plan --channel=3 --repair 'platforms;android-36'
grep -Fxq -- '--channel=3 platforms;android-36' "$events"
plan --channel=2 'platforms;android-canary-20261104' platform-tools
grep -Fxq -- '--channel=2 platforms;android-canary-20261104' "$events"
grep -Fxq -- '--channel=0 platform-tools' "$events"

: > "$events"
if ( export FAIL_ID='platforms;android-35'; plan 'platforms;android-34' "$FAIL_ID" 'platforms;android-33' ) 2>/dev/null; then
    die "Ignored failed package"
fi
[ -f "$SDK/platforms/android-34/android.jar" ]
[ ! -e "$SDK/platforms/android-33" ]
plan 'platforms;android-34' 'platforms;android-35' 'platforms;android-33'
[ "$(grep -c 'android-34' "$events")" = 1 ]
[ "$(grep -c 'android-35' "$events")" = 2 ]
[ "$(grep -c 'android-33' "$events")" = 1 ]
echo "PASS package validation, Java selection, custom Gradle settings, migration, multiple revisions, interrupted install and retry"
