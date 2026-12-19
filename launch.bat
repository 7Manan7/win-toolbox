@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

:: Prefer modern PowerShell 7+ (pwsh.exe), fallback to Windows PowerShell 5.1
set "PS_BIN="
where pwsh.exe >nul 2>&1
if not errorlevel 1 (
    set "PS_BIN=pwsh.exe"
) else (
    if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" (
        set "PS_BIN=%ProgramFiles%\PowerShell\7\pwsh.exe"
    ) else if exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" (
        set "PS_BIN=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
    ) else (
        set "PS_BIN=powershell.exe"
    )
)

"%PS_BIN%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Core\Script-Launcher.ps1" %*
endlocal
