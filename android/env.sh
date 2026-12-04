# Takomic Android build environment for Git Bash (this shell only).
# Usage:  . android/env.sh
R="${TAKOMIC_ANDROID_ROOT:-F:/AndroidDev}"
export JAVA_HOME="$R/jdk" ANDROID_HOME="$R/sdk" ANDROID_SDK_ROOT="$R/sdk" \
  ANDROID_AVD_HOME="$R/avd" ANDROID_USER_HOME="$R/user-home" ANDROID_EMULATOR_HOME="$R/user-home" \
  GRADLE_USER_HOME="$R/gradle-home" TEMP="$R/tmp" TMP="$R/tmp" TAKOMIC_BUILD_DIR="$R/build"
U="$(cygpath -u "$R")"
export PATH="$U/jdk/bin:$U/sdk/cmdline-tools/latest/bin:$U/sdk/platform-tools:$U/sdk/emulator:$PATH"
