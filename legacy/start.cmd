@echo off
rem Start the iPhone mic server (double-click, or run "start.cmd" / "start.cmd --speaker").
rem A .cmd file is not affected by the PowerShell execution policy.
chcp 65001 >nul
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  echo Creating virtual environment ^(first run only^)...
  py -3 -m venv .venv || goto :error
  ".venv\Scripts\python.exe" -m pip install --quiet --upgrade pip
  ".venv\Scripts\python.exe" -m pip install --quiet -r requirements.txt || goto :error
)
".venv\Scripts\python.exe" server.py %*
pause
exit /b

:error
echo Setup failed.
pause
