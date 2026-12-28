@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start_ai.ps1" "%~1"
if errorlevel 1 (
    pause
    exit /b 1
)
