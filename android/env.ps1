# Takomic Android build environment for PowerShell (this session only).
# Usage:  . .\android\env.ps1
$root = if ($env:TAKOMIC_ANDROID_ROOT) { $env:TAKOMIC_ANDROID_ROOT } else { 'F:\AndroidDev' }
$env:JAVA_HOME = "$root\jdk"
$env:ANDROID_HOME = "$root\sdk"
$env:ANDROID_SDK_ROOT = "$root\sdk"
$env:ANDROID_AVD_HOME = "$root\avd"
$env:ANDROID_USER_HOME = "$root\user-home"
$env:ANDROID_EMULATOR_HOME = "$root\user-home"
$env:GRADLE_USER_HOME = "$root\gradle-home"
$env:TEMP = "$root\tmp"
$env:TMP = "$root\tmp"
$env:TAKOMIC_BUILD_DIR = "$root\build"   # APKs land in $root\build\app\outputs\apk
$env:PATH = "$env:JAVA_HOME\bin;$env:ANDROID_HOME\cmdline-tools\latest\bin;$env:ANDROID_HOME\platform-tools;$env:ANDROID_HOME\emulator;$env:PATH"
