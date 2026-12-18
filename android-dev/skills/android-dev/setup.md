# Android tools on the phone

In Settings → Packages and tools choose a system, inspect the environment and compare each module to its
installed packages. Show the user the exact package IDs, APT packages, license texts and download sizes before
installing anything. An installed SDK can still lack a particular platform, NDK, CMake or Build-Tools revision.

## Where setup runs

- Choose a managed Ubuntu or Debian guest under Droidspaces to install tools there. This keeps the current
  IDE workspace, sessions and default Linux unchanged. Use the guest's account and enter the password only at
  the sudo prompt. Run **Prepare system and refresh APT** first if the JDK list is empty. The versions available
  for Linux dependencies such as OpenJDK, Clang, LLD and LLVM depend on the target's package index.
  The bundled setup uses `ANTIGEM_RUNTIME=chroot` inside the guest, with `ANTIGEM_USER` set to its own account.

- In the Ubuntu chroot the installer runs as root. The SDK lives under `/opt/antigem/android-sdk`, scripts under
  `/opt/antigem/share/antigem-android` and Gradle settings under the selected user's home. Use
  `sudo env ANTIGEM_RUNTIME=chroot ANTIGEM_USER="$(id -un)" bash /opt/antigem/share/antigem-android/android-setup.sh status`
  from that user's Ubuntu shell.
- From the Termux shell run `S="$PREFIX/share/antigem-android"` and `bash "$S/android-setup.sh" status`. The
  shared Ubuntu container for Android and REA has its SDK in `/root/android-sdk`. Run setup outside proot.
- Keep the whole `scripts/` directory from one revision. `files.json` must declare `packageApi` 2 and list
  `android-toolchain.sh`. Old shortcuts such as `sdk`, `ndk`, `java` and `kotlin` stop without choosing versions.

## Reviewed packages

Use `container` and `base` first if needed. The base step installs curl, git, Python and archive utilities.
`apt-cache pkgnames | grep -E '^openjdk-[0-9]+-jdk-headless$'` inside Ubuntu lists candidate Java majors.
`adev "sdkmanager --list --channel=0"` reads Google's catalog when the SDK works. Use the app's catalog for a new SDK.

The following Termux example shows the syntax for an already reviewed selection. Replace the IDs with the user's
choices. Omit `cmdline-tools;21.0` when the Java-based tools already exist. SDK Manager needs a JDK ≥ 17.
An OpenJDK-only plan uses `--confirm` without the Android license flag.

```bash
bash "$S/android-setup.sh" packages --confirm --accept-licenses \
  'jdk;21' 'cmdline-tools;21.0' 'platforms;android-37.0' 'build-tools;36.0.0' \
  'ndk;27.1.12297006' 'ndk;28.2.13676358' 'cmake;3.22.1'
bash "$S/android-setup.sh" launcher
bash "$S/android-setup.sh" status
```

- `--channel=0` is stable. Raise it to 1, 2 or 3 only for a reviewed preview. `--repair` rechecks selected
  packages and their adapters. A retry skips completed packages. The shared `platform-tools` path stays on the stable channel even in a mixed preview plan.
- `--migrate` backs up an older AntiGem `init.d/antigem-arm64.gradle` as `.before-versions` and removes its
  global NDK override. It preserves the phone ABI and React Native rules. A custom file blocks migration.
  Never remove other NDK directories or rewrite a project's version constraints.
- On ARM64 the installer pairs r27 with LLVM 18, r28 with LLVM 19 and r29 with LLVM 21.
  The adapter checks the selected NDK’s AndroidVersion.txt before testing compilation, linking and stripping.
  Termux:X11 requests `ndk;29.0.14206865`. Select it alongside r27b when working on both Dev apps.
  The selected NDK uses Ubuntu's Make and Python 3 to parse manifests and generate compilation databases.
  CMake uses the matching [Kitware Linux aarch64 release](https://cmake.org/download/), verified against the
  release SHA-256 list. Ubuntu supplies Ninja. Unsupported versions remain unavailable.
- For a selected Build-Tools revision on ARM64, setup also prepares Ubuntu's `zipalign` in that revision.
  Older Ubuntu releases of this tool can check `zipalign -c 4` but may lack `-P 16`. Use a recent native
  build when checking 16 KiB alignment. A fresh login profile includes only installed tool directories.
- The launcher reads the current Ubuntu user’s saved shell defaults from `~/.antigem-build-env.sh`. With no Java selection it prefers an installed Java 21. Choose a JDK for one command with
  `ADEV_JAVA_VERSION=17 adev ./gradlew --version`. An older JDK may work with a legacy wrapper.
- A fresh setup fills missing Gradle defaults for aapt2, memory, workers and ABI selection. It preserves custom
  paths and build limits. It configures the shell profile and the phone ABI rules. It disables AGP's
  SDK auto-download and [Gradle Java toolchain provisioning](https://docs.gradle.org/current/userguide/toolchains.html#sec:provisioning).
  `adev` also supplies these settings to Gradle. Check `local.properties`, `ndkPath`, Gradle
  init scripts, wrapper and toolchains separately. Project code and other package managers can still download files.
- Flutter setup leaves Android license decisions to the package review. `flutter` and `flutter-release`
  install Flutter and optional emulation of its release compiler. `node`
  installs Node for React Native. `adb` installs the host's Android device tools.
- After approval, `bash "$S/android-setup.sh" test compose --confirm-build` creates a sample under
  `~/AndroidProjects` and builds it. This can fetch the wrapper and dependencies. The Compose sample needs
  Android 37 and Build-Tools 36.0.0. Other test projects use `flutter` or `rn`.

## Checking an existing setup

From the plugin repository, `bash android-dev/tests/test-packages.sh` tests plan validation, launchers,
migration and retries with local fixtures. To exercise a prepared SDK on ARM64, run
`bash android-dev/tests/test-native-tools.sh "$ANDROID_HOME"`. It uses NDK 27.1.12297006, then
28.2.13676358, then 27.1 again. It checks the headers and the compiler in each compilation database.
It also checks CMake 3.22.1 and 3.31.6 with Ninja. Both tests work offline in temporary directories.

## Other commands

- `bash $S/android-setup.sh doctor`: versions of every tool.
- `bash $S/android-setup.sh flutter`: also updates Flutter to the latest stable.
- `bash $S/android-setup.sh clean-cache`: deletes Gradle's caches (frees GBs; every project's next build is slow and
  downloads again). Only when the disk is full or the user asks; never as part of a build.
- `bash $S/android-setup.sh uninstall-flutter` / `uninstall`: remove Flutter / the SDK, Flutter, Gradle's files
  and adev. The container, Java and Node.js stay (REA uses them). Only with the user's OK.
