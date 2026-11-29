<#
.SYNOPSIS
    Restores user environment variables and re-imports winget applications from an EnvBackup folder.
    Companion to Export-Environment.ps1. Backs up current settings before modifying anything,
    and supports -WhatIf diff preview.
.PARAMETER BackupDir
    Path to an EnvBackup_<date> folder. If omitted, prompts with existing backups in WinToolbox-Reports.
.PARAMETER ImportApps
    Re-installs exported applications using 'winget import -i apps.json'.
.PARAMETER SkipEnv
    Skips environment variable restoration and only performs app import.
.EXAMPLE
    .\Restore-Environment.ps1 -WhatIf
    .\Restore-Environment.ps1 -BackupDir "C:\Users\User\Documents\WinToolbox-Reports\EnvBackups\EnvBackup_20261124_0100"
    .\Restore-Environment.ps1 -ImportApps
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$BackupDir,
    [switch]$ImportApps,
    [switch]$SkipEnv
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

# 1. Locate Backup Directory
if (-not $BackupDir) {
    $reportDir = if (Get-Command Get-ToolboxReportDir -ErrorAction SilentlyContinue) {
        Get-ToolboxReportDir 'EnvBackups'
    } else {
        Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WinToolbox-Reports\EnvBackups'
    }

    $candidates = @()
    if (Test-Path -LiteralPath $reportDir) {
        $candidates = @(Get-ChildItem -LiteralPath $reportDir -Directory -Filter 'EnvBackup_*' | Sort-Object LastWriteTime -Descending)
    }

    if ($candidates.Count -gt 0) {
        Write-Host "`nAvailable Environment Backups:" -ForegroundColor Cyan
        for ($i = 0; $i -lt $candidates.Count; $i++) {
            Write-Host (" [{0,2}] {1}  ({2:yyyy-MM-dd HH:mm})" -f ($i + 1), $candidates[$i].Name, $candidates[$i].LastWriteTime)
        }
        $choice = (Read-Host "`nSelect backup number [1-$($candidates.Count)] or Enter custom path").Trim()
        if ($choice -match '^\d+$' -and [int]$choice -ge 1 -and [int]$choice -le $candidates.Count) {
            $BackupDir = $candidates[[int]$choice - 1].FullName
        } else {
            $BackupDir = $choice
        }
    } else {
        $BackupDir = Read-Host "Enter full path to EnvBackup folder"
    }
}

if (-not $BackupDir -or -not (Test-Path -LiteralPath $BackupDir)) {
    Write-Host "Backup directory not found: $BackupDir" -ForegroundColor Red
    return
}

Write-Host "`nLoading backup from: $BackupDir" -ForegroundColor Cyan

# 2. Restore User Environment Variables
if (-not $SkipEnv) {
    $userEnvFile = Join-Path $BackupDir 'env_user.json'
    if (Test-Path -LiteralPath $userEnvFile) {
        $backupVars = Get-Content -LiteralPath $userEnvFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $currentVars = [Environment]::GetEnvironmentVariables('User')

        Write-Host "`n=== User Environment Variables Audit ===" -ForegroundColor Cyan
        $diffList = @()

        foreach ($item in $backupVars) {
            $varName = $item.Name
            $targetVal = [string]$item.Value
            $currVal = if ($currentVars.ContainsKey($varName)) { [string]$currentVars[$varName] } else { $null }

            $action = if ($null -eq $currVal) { 'CREATE' }
                      elseif ($currVal -ne $targetVal) { 'UPDATE' }
                      else { 'SAME' }

            $diffList += [pscustomobject]@{
                Action   = $action
                Name     = $varName
                Current  = $currVal
                Incoming = $targetVal
            }

            $color = switch ($action) {
                'CREATE' { 'Green' }
                'UPDATE' { 'Yellow' }
                default  { 'DarkGray' }
            }
            Write-Host ("  [{0,-6}] {1} = {2}" -f $action, $varName, $(if ($action -eq 'UPDATE') { "$currVal -> $targetVal" } else { $targetVal })) -ForegroundColor $color
        }

        $pendingChanges = @($diffList | Where-Object { $_.Action -in 'CREATE', 'UPDATE' })
        if ($pendingChanges.Count -gt 0) {
            if ($PSCmdlet.ShouldProcess("User Environment", "Apply $($pendingChanges.Count) variable changes")) {
                # Safety backup of current user environment
                $preRestoreDir = if (Get-Command Get-ToolboxReportDir -ErrorAction SilentlyContinue) {
                    Get-ToolboxReportDir 'EnvBackups\PreRestore_SafetyBackup'
                } else {
                    Join-Path $env:TEMP 'PreRestore_SafetyBackup'
                }
                if (-not (Test-Path -LiteralPath $preRestoreDir)) { New-Item -Path $preRestoreDir -ItemType Directory -Force | Out-Null }
                
                $currentVars.GetEnumerator() | Sort-Object Name | ForEach-Object {
                    [pscustomobject]@{ Name = $_.Name; Value = [string]$_.Value }
                } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $preRestoreDir 'env_user_before_restore.json') -Encoding UTF8
                Write-Host "`n[+] Current user environment saved to safety backup: $preRestoreDir" -ForegroundColor DarkGray

                foreach ($chg in $pendingChanges) {
                    [Environment]::SetEnvironmentVariable($chg.Name, $chg.Incoming, 'User')
                }

                # Broadcast environment update
                Add-Type -Namespace Win32 -Name NativeEnv -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
                $res = [UIntPtr]::Zero
                [Win32.NativeEnv]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$res) | Out-Null
                Write-Host "[+] Successfully applied $($pendingChanges.Count) user environment variables." -ForegroundColor Green
            }
        } else {
            Write-Host "All user environment variables already match the backup." -ForegroundColor Green
        }
    } else {
        Write-Host "No env_user.json found in backup directory." -ForegroundColor Yellow
    }
}

# 3. Optional winget app restore
$appsJson = Join-Path $BackupDir 'apps.json'
if (Test-Path -LiteralPath $appsJson) {
    Write-Host "`n=== Application Manifest Found (apps.json) ===" -ForegroundColor Cyan
    $doImport = $ImportApps
    if (-not $doImport) {
        $ans = (Read-Host "Run 'winget import' to reinstall missing applications from apps.json? [y/N]").Trim()
        $doImport = [bool]($ans -match '^[Yy]')
    }

    if ($doImport) {
        if (Get-Command winget -ErrorAction SilentlyContinue) {
            if ($PSCmdlet.ShouldProcess($appsJson, "Import packages via winget")) {
                Write-Host "Invoking winget import..." -ForegroundColor Cyan
                winget import -i $appsJson --accept-package-agreements --accept-source-agreements
                Write-Host "Application import finished." -ForegroundColor Green
            }
        } else {
            Write-Host "winget command not available; cannot import applications." -ForegroundColor Red
        }
    }
}

Write-Host "`nRestore operation complete." -ForegroundColor Green
