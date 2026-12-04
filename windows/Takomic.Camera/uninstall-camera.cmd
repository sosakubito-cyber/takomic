@echo off
rem Removes the Takomic Camera spike (needs administrator).
setlocal
net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
set "DEST=%ProgramFiles%\TakomicCameraSpike"
set "RESULT=%~dp0install-result.txt"
echo uninstall %date% %time% > "%RESULT%"
if exist "%DEST%\takomic-camera.exe" "%DEST%\takomic-camera.exe" stop >nul 2>&1
regsvr32 /u /s "%DEST%\takomic_camera_source.dll"
net stop FrameServerMonitor >nul 2>&1
net stop FrameServer >nul 2>&1
rmdir /s /q "%DEST%"
rmdir /s /q "%ProgramData%\TakomicCamera"
echo OK >> "%RESULT%"
echo Removed.
timeout /t 5
