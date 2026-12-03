@echo off
rem MSoA for Windows — the command Windows users type.
rem
rem Prefers PowerShell 7 when it is installed and falls back to the Windows
rem PowerShell 5.1 that ships with Windows 10 and 11. ExecutionPolicy Bypass is
rem per process: a machine whose policy forbids scripts still runs msoa, and the
rem policy itself is left alone.
setlocal
set "MSOAG_SHELL=powershell.exe"
where pwsh.exe >nul 2>nul && set "MSOAG_SHELL=pwsh.exe"
"%MSOAG_SHELL%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0msoa.ps1" %*
exit /b %ERRORLEVEL%
