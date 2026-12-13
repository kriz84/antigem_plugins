# Troubleshooting builds on the phone

Read the first error of a failed build (`What went wrong`, `e:` lines, `error:`), not the whole log.

| Error | Cause | Fix |
| --- | --- | --- |
| `adev: command not found` | the launcher step is missing | `bash $PREFIX/share/antigem-android/android-setup.sh launcher` (or Settings → Android Development) |
| `SDK location not found` / `ANDROID_HOME` not set | the build ran outside `adev` | run it through `adev`; or write `sdk.dir=/root/android-sdk` to the project's `local.properties` |
| `Server returned HTTP response code: 5xx` downloading `gradle-…-bin.zip` | GitHub (where services.gradle.org redirects) is having trouble | run the build again later; or `bash $S/android-setup.sh gradle-dist <project dir>` (curl with retries). If GitHub stays down, add `--mirror <url>` with a Gradle mirror the user agrees to; the zip must match Gradle's official checksum or it is refused |
| `AAPT2 … Daemon startup failed`, `aapt2 … Syntax error`, `Exec format error` for aapt2 | Gradle uses Google's x86_64 aapt2 | check `/root/.gradle/gradle.properties` has `android.aapt2FromMavenOverride=/data/data/com.termux/files/usr/bin/aapt2` (fresh SDK setup writes it); a project's own `gradle.properties` must not set another one; `pkg install aapt2` if Termux's is missing |
| `… requires … to compile against version NN or later of the Android APIs` | a library needs a newer compileSdk | review the compile SDK requirement and select its platform in Settings |
| `Dependency requires at least JVM runtime version 17` / `Unsupported class file major version` | old Gradle / AGP with Java 21 | choose a compatible installed JDK for this build using `ADEV_JAVA_VERSION` |
| `sdkmanager: … android: not found` | command-line tools ≥ 22 (native x86_64 `android` binary) | check the existing command-line tools before selecting the Java-based 21.0 package |
| `Could not GET https://dl.google.com/…` / `Could not resolve …` | network, or a typo in a dependency | check the network; check the coordinates on maven |
| Build killed, `Gradle build daemon disappeared unexpectedly`, `Killed` | Android killed it for memory | close other apps; lower `org.gradle.jvmargs` (`-Xmx1536m`) and `org.gradle.workers.max` (2) in `/root/.gradle/gradle.properties`; keep AntiGem in the foreground |
| Very slow first build | proot + downloads | normal: 5–15 min the first time, 1–3 min after |
| `Unable to delete directory … build` | a file is still open, or the build ran from two places at once | wait for the other build; delete the `build` folder and retry |
| `No space left on device` | Gradle's caches grow by GBs | `bash $S/android-setup.sh clean-cache`; delete old projects' `build` folders |
| `INSTALL_FAILED_*` | see `run-on-phone.md` | |
| `llvm-strip` or `ninja` fails with `Exec format error` | incompatible host binaries | review the exact NDK or CMake package and select repair for that revision |
| The APK has only `lib/arm64-v8a` | phone ABI rule | use `ADEV_ALL_ABIS=1` only if all required targets are supported |

## The NDK (C/C++ code)

Read the project's `ndkVersion`, `ndkPath`, CMake version and every module's ABI requirements. Look for an old
`ext.ndkVersion` rule in `~/.gradle/init.d/antigem-arm64.gradle`. Review migration with the user (`setup.md`).
The versioned installer adapts r27, r28 and r29 separately, verifies the host compiler and keeps Android's headers,
target libraries and compiler runtime. CMake must report the selected release when invoked from its SDK directory.
If the required revision is unsupported, report that limitation and keep the original project settings.

## Flutter

| Error | Fix |
| --- | --- |
| `Woah! You appear to be trying to run flutter as root` | a warning only: the container's user is root |
| `gen_snapshot: … Exec format error` / `cannot execute binary file` (release or profile builds) | Flutter has no arm64-Linux gen_snapshot (see `flutter.md` → release builds) |
| `Android sdkmanager not found` in `flutter doctor` | harmless when builds work; check the selected command-line tools if a build says it |
| `Unable to locate Android SDK` | `adev flutter config --android-sdk /root/android-sdk` |

## React Native

| Error | Fix |
| --- | --- |
| `npx … EACCES` / `ENOSPC` | the project is outside the Termux home, or the disk is full |
| `Unable to load script. Make sure you're running Metro` on the phone | the debug APK loads JS from Metro: start Metro (`react-native.md`), or build release |
| `Could not start '/root/android-sdk/cmake/3.22.1/bin/cmake'` | select and verify CMake 3.22.1 for this project |

`S` above is the folder with `android-setup.sh`: `$PREFIX/share/antigem-android`.
