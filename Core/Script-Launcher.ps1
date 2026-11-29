<#
.SYNOPSIS
    Interactive CLI launcher for the Windows Toolbox.
    Discovers and categorizes all .ps1 scripts in the toolbox.
    Elevates on demand for scripts requiring administrator privileges.
#>
[CmdletBinding()]
param()

# Determine the repository root dynamically (parent of Core/)
$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $RepoRoot -or -not (Test-Path $RepoRoot)) {
    $RepoRoot = (Get-Location).Path
}

# Import common module if present
$commonModule = Join-Path $PSScriptRoot 'Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

function Test-CurrentAdmin {
    if (Get-Command Test-IsAdmin -ErrorAction SilentlyContinue) {
        return (Test-IsAdmin)
    }
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$isAdmin = Test-CurrentAdmin
$adminTitle = if ($isAdmin) { ' (Admin)' } else { '' }
try { $Host.UI.RawUI.WindowTitle = "Windows Toolbox Launcher$adminTitle" } catch { }

# Locate scripts folder dynamically relative to repo root
$ScriptsFolder = Join-Path $RepoRoot 'Scripts'
if (-not (Test-Path $ScriptsFolder)) {
    $ScriptsFolder = $RepoRoot
}

function Get-ToolboxScripts {
    if (-not (Test-Path $ScriptsFolder)) { return @() }
    @(Get-ChildItem -Path $ScriptsFolder -Filter *.ps1 -File -Recurse |
        Where-Object {
            $_.FullName -ne $PSCommandPath -and
            $_.Name -notmatch '^(launch|launch-gui|Script-Launcher|Toolbox-GUI)\.ps1$'
        } |
        Sort-Object FullName)
}

function Test-ScriptRequiresAdmin([string]$FilePath) {
    try {
        $content = Get-Content -LiteralPath $FilePath -TotalCount 15 -ErrorAction SilentlyContinue
        return [bool]($content -match '(?i)^\s*#Requires\s+-RunAsAdministrator')
    }
    catch {
        return $false
    }
}

# Determine PowerShell binary (prefer pwsh.exe if available)
$psExe = if ($PSVersionTable.PSEdition -eq 'Core') {
    $pwsh = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if ($pwsh) { $pwsh.Source } else { 'powershell.exe' }
} else {
    $pwsh = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if ($pwsh) { $pwsh.Source } else { 'powershell.exe' }
}

while ($true) {
    Clear-Host
    $isAdmin = Test-CurrentAdmin
    Write-Host "======================================================" -ForegroundColor Cyan
    Write-Host "             Windows Toolbox Launcher                 " -ForegroundColor Cyan
    Write-Host "======================================================" -ForegroundColor Cyan
    
    $statusText = if ($isAdmin) { "Administrator (Elevated)" } else { "Standard User (Non-Elevated)" }
    $statusColor = if ($isAdmin) { "Green" } else { "Yellow" }
    Write-Host "Status: $statusText" -ForegroundColor $statusColor
    Write-Host "Engine: $($PSVersionTable.PSVersion) ($psExe)" -ForegroundColor DarkGray
    Write-Host "Path  : $ScriptsFolder`n" -ForegroundColor DarkGray

    if (-not (Test-Path $ScriptsFolder)) {
        Write-Host "Error: Scripts folder not found: $ScriptsFolder" -ForegroundColor Red
        Read-Host "`nPress Enter to exit"
        break
    }

    $scripts = Get-ToolboxScripts
    if ($scripts.Count -eq 0) {
        Write-Host "No PowerShell scripts found in $ScriptsFolder." -ForegroundColor Yellow
    }
    else {
        $lastCategory = $null
        for ($i = 0; $i -lt $scripts.Count; $i++) {
            $rel = $scripts[$i].FullName.Substring($ScriptsFolder.Length).TrimStart('\', '/')
            $parts = $rel -split '[\\/]'
            $category = if ($parts.Length -gt 1) { $parts[0] } else { 'General' }

            if ($category -ne $lastCategory) {
                Write-Host "`n[$category]" -ForegroundColor Yellow
                $lastCategory = $category
            }

            $scriptName = if ($parts.Length -gt 1) { $parts[1..($parts.Length - 1)] -join '\' } else { $parts[0] }
            $reqAdmin = Test-ScriptRequiresAdmin $scripts[$i].FullName
            $badge = if ($reqAdmin) { " [Admin]" } else { "" }
            $badgeColor = if ($reqAdmin) { "Red" } else { "White" }

            Write-Host ("  [{0,2}] " -f ($i + 1)) -NoNewline
            Write-Host "$scriptName" -NoNewline
            if ($badge) {
                Write-Host "$badge" -ForegroundColor Yellow
            } else {
                Write-Host ""
            }
        }
    }

    Write-Host "`n------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "[G] GUI Mode   [R] Refresh   [Q] Quit" -ForegroundColor DarkGray
    $choice = (Read-Host "Enter script number to run").Trim()

    switch -Regex ($choice) {
        '^[Qq]$' { return }
        '^[Rr]$' { continue }
        '^[Gg]$' {
            $guiScript = Join-Path $PSScriptRoot 'Toolbox-GUI.ps1'
            if (Test-Path -LiteralPath $guiScript) {
                Write-Host "`nLaunching GUI..." -ForegroundColor Cyan
                # Windows PowerShell 5.1 guarantees WPF desktop support
                Start-Process powershell.exe -WorkingDirectory "$RepoRoot" -ArgumentList @(
                    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$guiScript`""
                )
            } else {
                Write-Host "Toolbox-GUI.ps1 not found in $PSScriptRoot." -ForegroundColor Red
                Start-Sleep -Seconds 1
            }
            continue
        }
        '^\d+$' {
            $n = [int]$choice
            if ($n -lt 1 -or $n -gt $scripts.Count) {
                Write-Host "Invalid selection. Please choose a number between 1 and $($scripts.Count)." -ForegroundColor Red
                Start-Sleep -Seconds 1
                continue
            }
            $target = $scripts[$n - 1]
            $reqAdmin = Test-ScriptRequiresAdmin $target.FullName

            $extra = (Read-Host "Arguments for $($target.Name) (optional, e.g. -WhatIf, Enter to skip)").Trim()

            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$($target.FullName)`"")
            if ($extra) {
                $parsedArgs = [System.Management.Automation.PSParser]::Tokenize($extra, [ref]$null) |
                    Where-Object { $_.Type -in 'CommandArgument', 'CommandParameter', 'String', 'Number' } |
                    ForEach-Object {
                        if ($_.Content -match '\s') { "`"$($_.Content)`"" } else { $_.Content }
                    }
                if ($parsedArgs) {
                    $argList += $parsedArgs
                } else {
                    $argList += ($extra -split '\s+')
                }
            }

            if ($reqAdmin -and -not (Test-CurrentAdmin)) {
                Write-Host "`n>>> Elevation Required: $($target.Name) requires Administrator privileges." -ForegroundColor Yellow
                Write-Host ">>> Requesting UAC elevation to run in an elevated window...`n" -ForegroundColor Cyan
                
                $elevatedArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', "`"$($target.FullName)`"")
                if ($extra) {
                    $elevatedArgs += if ($parsedArgs) { $parsedArgs } else { ($extra -split '\s+') }
                }

                try {
                    Start-Process $psExe -Verb RunAs -WorkingDirectory $target.DirectoryName -ArgumentList $elevatedArgs
                    Write-Host ">>> Launched elevated process." -ForegroundColor Green
                }
                catch {
                    Write-Host ">>> Elevation cancelled or denied: $($_.Exception.Message)" -ForegroundColor Red
                }
                Read-Host "Press Enter to return to the menu"
                continue
            }

            Write-Host "`n>>> Running $($target.FullName)...`n" -ForegroundColor Green
            Push-Location $target.DirectoryName
            try {
                $proc = Start-Process $psExe -ArgumentList $argList -Wait -NoNewWindow -PassThru
                $exitCode = $proc.ExitCode
            }
            catch {
                Write-Host "Execution error: $($_.Exception.Message)" -ForegroundColor Red
                $exitCode = -1
            }
            finally {
                Pop-Location
            }

            Write-Host "`n>>> Finished (exit code: $exitCode)" -ForegroundColor $(if ($exitCode -eq 0) { 'Green' } else { 'Yellow' })
            Read-Host "Press Enter to return to the menu"
        }
        default {
            Write-Host "Invalid input." -ForegroundColor Red
            Start-Sleep -Seconds 1
        }
    }
}
