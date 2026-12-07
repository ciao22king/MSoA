@echo off
rem MSoA setup for Windows - double-click, or pass the switches through.
rem
rem   setup.bat                    install for this user
rem   setup.bat -Silent -NoModel   what a package manager runs
rem   setup.bat -Uninstall         remove it again
rem
rem It only finds a PowerShell and hands it setup.ps1, which does the work.
setlocal

set "MSOAG_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
where pwsh.exe >nul 2>nul && set "MSOAG_PS=pwsh.exe"
if not defined MSOAG_PS goto :nops
if not exist "%MSOAG_PS%" if /i not "%MSOAG_PS%"=="pwsh.exe" goto :nops

"%MSOAG_PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" %*
exit /b %ERRORLEVEL%

:nops
echo msoa-setup: PowerShell was not found on this machine. >&2
exit /b 69
