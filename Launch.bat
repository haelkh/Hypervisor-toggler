@echo off
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -windowstyle hidden -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)
PowerShell -NoProfile -ExecutionPolicy Bypass -File "%~dp0SystemToggle.ps1"
pause
