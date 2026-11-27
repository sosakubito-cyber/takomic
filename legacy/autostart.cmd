@echo off
rem Register / remove the hidden autostart at Windows logon (no admin needed).
rem   autostart.cmd          -> add "iPhone Mic" to the Startup folder and start it now
rem   autostart.cmd remove   -> remove it and stop the running server
cd /d "%~dp0"
if not exist ".venv\Scripts\pythonw.exe" (
  echo Run start.cmd once first to create the environment.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'iPhone Mic.lnk';" ^
  "if ('%1' -eq 'remove') {" ^
  "  Remove-Item $lnk -ErrorAction SilentlyContinue;" ^
  "  Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'pythonw.exe.*server\.py' -and $_.CommandLine -notmatch '--port' } | ForEach-Object { Stop-Process -Id $_.ProcessId };" ^
  "  'Removed autostart.'" ^
  "} else {" ^
  "  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk);" ^
  "  $s.TargetPath = (Resolve-Path '.venv\Scripts\pythonw.exe').Path;" ^
  "  $s.Arguments = 'server.py';" ^
  "  $s.WorkingDirectory = (Get-Location).Path;" ^
  "  $s.Description = 'iPhone Mic server (iphone-mic)';" ^
  "  $s.Save();" ^
  "  Start-Process -FilePath $s.TargetPath -ArgumentList 'server.py' -WorkingDirectory $s.WorkingDirectory;" ^
  "  'Autostart registered: ' + $lnk" ^
  "}"
timeout /t 3 >nul
