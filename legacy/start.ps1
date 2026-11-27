# Start the iPhone mic server. Creates .venv on first run.
# Usage:  .\start.ps1            (send to VB-CABLE)
#         .\start.ps1 --speaker  (test through the speakers)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$py = Join-Path $PSScriptRoot '.venv\Scripts\python.exe'
if (-not (Test-Path $py)) {
    Write-Host 'Creating virtual environment (first run only)...'
    py -3 -m venv .venv
    & $py -m pip install --quiet --upgrade pip
    & $py -m pip install --quiet -r requirements.txt
}
& $py server.py @args
