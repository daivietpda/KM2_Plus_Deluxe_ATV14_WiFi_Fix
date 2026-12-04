@echo off
setlocal
chcp 65001 >nul
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0BUILD_HELPER.ps1"
set "RC=%ERRORLEVEL%"
pause
exit /b %RC%
