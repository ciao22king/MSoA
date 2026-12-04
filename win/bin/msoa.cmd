@echo off
rem MSoA for Windows — the command Windows users type.
rem
rem Prefers PowerShell 7 when it is installed and falls back to the Windows
rem PowerShell the machine already has: 5.1 on Windows 10 and 11, 4.0 on 8.1,
rem 3.0 on 8, and 2.0 on Windows 7 and Windows XP SP3.
rem
rem The check is a plain "for" over PATH, not "where": where.exe is not on every
rem Windows this runs on, and this file is the one thing that must start there.
rem ExecutionPolicy Bypass is per process: a machine whose policy forbids scripts
rem still runs msoa, and the policy itself is left alone.
setlocal
set "MSOAG_SHELL=powershell.exe"
for %%I in (pwsh.exe) do if not "%%~$PATH:I"=="" set "MSOAG_SHELL=pwsh.exe"
if "%MSOAG_SHELL%"=="powershell.exe" if exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" set "MSOAG_SHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
"%MSOAG_SHELL%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0msoa.ps1" %*
exit /b %ERRORLEVEL%
