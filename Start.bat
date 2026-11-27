@echo off
setlocal

set "APP_ROOT=%~dp0"
for %%I in ("%APP_ROOT%.") do set "APP_ROOT=%%~fI"
cd /d "%APP_ROOT%"

set "POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%POWERSHELL%" (
    echo Windows PowerShell could not be found. DailyWorks cannot start.
    pause
    exit /b 1
)

"%POWERSHELL%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%APP_ROOT%\Start.ps1"
exit /b %ERRORLEVEL%
