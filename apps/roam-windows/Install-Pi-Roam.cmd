@echo off
setlocal
set "PSModulePath="
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -File "%~dp0Install-Pi-Roam.ps1"
if errorlevel 1 (
    echo Pi Roam setup failed. See the message above.
    pause
    exit /b 1
)
