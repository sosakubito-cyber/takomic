@echo off
rem Turns the Takomic Camera spike on. It stays on until the (minimized)
rem takomic-camera window is closed, Enter is pressed in it, or
rem "takomic-camera stop" is run.
start "Takomic Camera" /min "%ProgramFiles%\TakomicCameraSpike\takomic-camera.exe"
