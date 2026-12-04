@echo off
setlocal
chcp 65001 >nul
if "%~1"=="" goto :usage
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0km2_atv14_tool.ps1" -Mode Verify -Target "%~1" -ExpectedSerial "%~2"
set "RC=%ERRORLEVEL%"
pause
exit /b %RC%
:usage
echo Usage: %~nx0 IP_OR_ADB_SERIAL [EXPECTED_SERIAL]
exit /b 64
