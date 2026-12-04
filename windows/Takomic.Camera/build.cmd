@echo off
rem Builds the spike with the GNU Rust toolchain (no Visual Studio needed).
rem Output: target\release\takomic_camera_source.dll and takomic-camera.exe
cd /d "%~dp0"
cargo build --release || exit /b 1
target\release\takomic-camera.exe selftest "%~dp0target\release\takomic_camera_source.dll" "%~dp0target"
