@echo off
rem Installs the Takomic Camera spike media source (needs administrator).
rem Copies the DLL where the Frame Server services (Local Service / Local
rem System) can read it, registers its CLSID in HKLM, and creates a log folder.
rem Run it from Explorer (double-click), not from a packaged app's shell.
setlocal
net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
set "SRC=%~dp0target\release"
set "DEST=%ProgramFiles%\TakomicCameraSpike"
set "RESULT=%~dp0install-result.txt"
echo install %date% %time% > "%RESULT%"
rem The services keep the DLL loaded; stop them so it can be replaced.
net stop FrameServerMonitor >nul 2>&1
net stop FrameServer >nul 2>&1
if not exist "%DEST%" mkdir "%DEST%"
copy /y "%SRC%\takomic_camera_source.dll" "%DEST%\" >> "%RESULT%" 2>&1 || goto fail
copy /y "%SRC%\takomic-camera.exe" "%DEST%\" >> "%RESULT%" 2>&1 || goto fail
regsvr32 /s "%DEST%\takomic_camera_source.dll" || goto fail
if not exist "%ProgramData%\TakomicCamera" mkdir "%ProgramData%\TakomicCamera"
icacls "%ProgramData%\TakomicCamera" /grant *S-1-1-0:(OI)(CI)M >nul
reg query "HKLM\Software\Classes\CLSID\{1D2C7BDC-028D-41A5-94D9-81A85D185209}\InprocServer32" >> "%RESULT%" 2>&1
echo OK >> "%RESULT%"
echo Installed to %DEST%
timeout /t 5
exit /b 0
:fail
echo FAILED >> "%RESULT%"
echo Install failed. See %RESULT%
pause
exit /b 1
