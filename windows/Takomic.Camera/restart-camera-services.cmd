@echo off
rem Dev helper: force-restarts the Windows camera services (needs administrator).
rem Use when FrameServer is stuck in STOP_PENDING while testing the spike.
setlocal
net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
set "RESULT=%~dp0install-result.txt"
echo restart-services %date% %time% > "%RESULT%"
taskkill /f /fi "SERVICES eq FrameServer" >> "%RESULT%" 2>&1
taskkill /f /fi "SERVICES eq FrameServerMonitor" >> "%RESULT%" 2>&1
net start FrameServer >> "%RESULT%" 2>&1
net start FrameServerMonitor >> "%RESULT%" 2>&1
sc query FrameServer >> "%RESULT%" 2>&1
echo OK >> "%RESULT%"
