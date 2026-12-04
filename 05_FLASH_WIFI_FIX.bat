@echo off
setlocal
chcp 65001 >nul
if "%~1"=="" goto :usage
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0km2_atv14_tool.ps1" -Mode FlashWifiFix -Target "%~1" -ExpectedSerial "%~2"
set "RC=%ERRORLEVEL%"
pause
exit /b %RC%
:usage
echo Usage: %~nx0 USB_ADB_SERIAL [EXPECTED_SERIAL]
echo Luu y: Buoc FlashWifiFix dung fastbootd qua cap USB noi giua PC va box.
exit /b 64
