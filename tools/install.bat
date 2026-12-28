@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" "%~1"
if errorlevel 1 (
    echo Installation failed.
    if "%~1"=="" pause
    exit /b 1
)
if "%~1"=="" pause
exit /b 0
