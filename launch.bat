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

if /i "%~1"=="-gui" goto run_gui
if /i "%~1"=="--gui" goto run_gui
if /i "%~1"=="/gui" goto run_gui

"%PS_BIN%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Core\Script-Launcher.ps1" %*
goto end

:run_gui
shift
:: Run GUI with -STA; fallback to powershell.exe if pwsh fails to load desktop assemblies
"%PS_BIN%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Core\Toolbox-GUI.ps1" %*
if errorlevel 1 if /i not "%PS_BIN%"=="powershell.exe" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Core\Toolbox-GUI.ps1" %*
)

:end
endlocal
