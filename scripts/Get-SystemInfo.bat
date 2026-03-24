@echo off
:: Elevate to admin and run the PowerShell script
net session >nul 2>&1 || (powershell -Command "Start-Process '%~f0' -Verb RunAs" & exit /b)
powershell -ExecutionPolicy Bypass -File "%~dp0Get-SystemInfo.ps1"
pause
