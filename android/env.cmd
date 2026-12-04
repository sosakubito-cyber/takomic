@echo off
rem Takomic Android build environment. Everything big lives on F:\AndroidDev
rem (the C drive is kept free). Nothing here is set permanently.
rem Usage:  call android\env.cmd   (cmd)   or   . android\env.ps1   (PowerShell)
if "%TAKOMIC_ANDROID_ROOT%"=="" set "TAKOMIC_ANDROID_ROOT=F:\AndroidDev"
set "JAVA_HOME=%TAKOMIC_ANDROID_ROOT%\jdk"
set "ANDROID_HOME=%TAKOMIC_ANDROID_ROOT%\sdk"
set "ANDROID_SDK_ROOT=%TAKOMIC_ANDROID_ROOT%\sdk"
set "ANDROID_AVD_HOME=%TAKOMIC_ANDROID_ROOT%\avd"
set "ANDROID_USER_HOME=%TAKOMIC_ANDROID_ROOT%\user-home"
set "ANDROID_EMULATOR_HOME=%TAKOMIC_ANDROID_ROOT%\user-home"
set "GRADLE_USER_HOME=%TAKOMIC_ANDROID_ROOT%\gradle-home"
set "TEMP=%TAKOMIC_ANDROID_ROOT%\tmp"
set "TMP=%TAKOMIC_ANDROID_ROOT%\tmp"
set "TAKOMIC_BUILD_DIR=%TAKOMIC_ANDROID_ROOT%\build"
set "PATH=%JAVA_HOME%\bin;%ANDROID_HOME%\cmdline-tools\latest\bin;%ANDROID_HOME%\platform-tools;%ANDROID_HOME%\emulator;%PATH%"
