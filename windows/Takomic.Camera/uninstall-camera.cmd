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
rem Turn the camera off (any running control app), then unregister.
taskkill /f /im takomic-camera.exe >nul 2>&1
regsvr32 /u /s "%DEST%\takomic_camera_source.dll"
rem The camera services may still have the DLL loaded. Restart them with
rem taskkill ("net stop" could hang in STOP_PENDING); they start on demand.
taskkill /f /fi "SERVICES eq FrameServer" >nul 2>&1
taskkill /f /fi "SERVICES eq FrameServerMonitor" >nul 2>&1
rmdir /s /q "%DEST%"
rmdir /s /q "%ProgramData%\TakomicCamera"
rem Report what is left (nothing is expected).
reg query "HKLM\Software\Classes\CLSID\{1D2C7BDC-028D-41A5-94D9-81A85D185209}" >> "%RESULT%" 2>&1 && echo LEFT: registry >> "%RESULT%"
if exist "%DEST%" echo LEFT: %DEST% >> "%RESULT%"
if exist "%ProgramData%\TakomicCamera" echo LEFT: %ProgramData%\TakomicCamera >> "%RESULT%"
echo OK >> "%RESULT%"
echo Removed.
timeout /t 5
