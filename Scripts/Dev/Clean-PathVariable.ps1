<#
.SYNOPSIS
    Audits User and Machine PATH environment variables for duplicate entries and missing/dead directories.
    Backs up the current PATH to Documents\WinToolbox-Reports\PathBackups before making changes.
.PARAMETER Scope
    User, Machine, or Both (default Both).
.PARAMETER RemoveDead
    Remove directories that do not exist on disk.
.PARAMETER RemoveDuplicates
    Remove redundant duplicate entries.
.EXAMPLE
    .\Clean-PathVariable.ps1 -WhatIf
    .\Clean-PathVariable.ps1 -RemoveDuplicates -RemoveDead
    .\Clean-PathVariable.ps1 -Scope User
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('User', 'Machine', 'Both')]
    [string]$Scope = 'Both',
    [switch]$RemoveDead,
    [switch]$RemoveDuplicates
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

$isAdmin = if (Get-Command Test-IsAdmin -ErrorAction SilentlyContinue) { Test-IsAdmin } else {
    [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent().IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if ($Scope -in 'Machine', 'Both' -and -not $isAdmin) {
    Write-Warning "Modifying Machine PATH requires Administrator privileges. Machine scope will be audited in read-only mode."
}

$reportDir = if (Get-Command Get-ToolboxReportDir -ErrorAction SilentlyContinue) {
    Get-ToolboxReportDir 'PathBackups'
} else {
    Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WinToolbox-Reports\PathBackups'
}
if (-not (Test-Path -LiteralPath $reportDir)) { New-Item -Path $reportDir -ItemType Directory -Force | Out-Null }

$scopesToProcess = if ($Scope -eq 'Both') { @('User', 'Machine') } else { @($Scope) }

function Broadcast-EnvChange {
    try {
        Add-Type -Namespace Win32 -Name NativePathMsg -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@ -ErrorAction SilentlyContinue
        $res = [UIntPtr]::Zero
        [Win32.NativePathMsg]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$res) | Out-Null
    } catch { }
}

foreach ($targetScope in $scopesToProcess) {
    Write-Host "`n======================================================" -ForegroundColor Cyan
    Write-Host "             $targetScope PATH Audit                  " -ForegroundColor Cyan
    Write-Host "======================================================" -ForegroundColor Cyan

    $regPath = if ($targetScope -eq 'User') {
        'HKCU:\Environment'
    } else {
        'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
    }

    if (-not (Test-Path -LiteralPath $regPath)) {
        Write-Host "Registry path not found: $regPath" -ForegroundColor Red
        continue
    }

    $regItem = Get-Item -LiteralPath $regPath
    $rawPath = $regItem.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)

    if (-not $rawPath) {
        Write-Host "No PATH variable found in $targetScope environment." -ForegroundColor DarkGray
        continue
    }

    # Backup current PATH
    $backupFile = Join-Path $reportDir ("Path_{0}_{1:yyyyMMdd_HHmmss}.txt" -f $targetScope, (Get-Date))
    Set-Content -LiteralPath $backupFile -Value $rawPath -Encoding UTF8
    Write-Host "Safety backup created: $backupFile" -ForegroundColor DarkGray

    $rawEntries = @($rawPath -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $audited = @()
    for ($i = 0; $i -lt $rawEntries.Count; $i++) {
        $entry = $rawEntries[$i]
        $normalized = $entry.TrimEnd('\', '/')
        $expanded = [Environment]::ExpandEnvironmentVariables($entry)

        $isDuplicate = $seen.Contains($normalized)
        $isDead = $false

        if (-not $isDuplicate) {
            $seen.Add($normalized) | Out-Null
        }

        # Check if path exists
        if (-not (Test-Path -LiteralPath $expanded)) {
            $isDead = $true
        }

        $status = if ($isDuplicate) { 'DUPLICATE' }
                  elseif ($isDead)  { 'DEAD PATH' }
                  else              { 'OK' }

        $audited += [pscustomobject]@{
            Index       = $i + 1
            Status      = $status
            RawEntry    = $entry
            Expanded    = $expanded
            IsDuplicate = $isDuplicate
            IsDead      = $isDead
        }

        $color = switch ($status) {
            'OK'        { 'Green' }
            'DUPLICATE' { 'Yellow' }
            'DEAD PATH' { 'Red' }
        }
        Write-Host (' [{0,2}] [{1,-9}] {2}' -f ($i + 1), $status, $entry) -ForegroundColor $color
    }

    $dupCount  = @($audited | Where-Object IsDuplicate).Count
    $deadCount = @($audited | Where-Object IsDead).Count

    Write-Host "`nAudit Summary: $($rawEntries.Count) total entries ($dupCount duplicates, $deadCount dead paths)." -ForegroundColor Cyan

    $canEdit = ($targetScope -eq 'User' -or $isAdmin)
    if (-not $canEdit) {
        Write-Host "Skipping modifications for Machine PATH (requires Administrator elevation)." -ForegroundColor Yellow
        continue
    }

    $doCleanDups = $RemoveDuplicates
    $doCleanDead = $RemoveDead

    if (-not $doCleanDups -and -not $doCleanDead -and ($dupCount -gt 0 -or $deadCount -gt 0)) {
        $ans = (Read-Host "`nClean this PATH? [D]uplicates only, [B]oth dead & duplicates, [Enter to skip]").Trim()
        if ($ans -match '^[Dd]$') { $doCleanDups = $true }
        elseif ($ans -match '^[Bb]$') { $doCleanDups = $true; $doCleanDead = $true }
    }

    if ($doCleanDups -or $doCleanDead) {
        $kept = @()
        foreach ($item in $audited) {
            if ($doCleanDups -and $item.IsDuplicate) { continue }
            if ($doCleanDead -and $item.IsDead)      { continue }
            $kept += $item.RawEntry
        }

        $newPath = $kept -join ';'
        $msg = "Update $targetScope PATH from $($rawEntries.Count) to $($kept.Count) entries"

        if ($PSCmdlet.ShouldProcess("$targetScope PATH", $msg)) {
            Set-ItemProperty -LiteralPath $regPath -Name Path -Value $newPath -Type ExpandString
            Write-Host "[+] $targetScope PATH cleaned and updated." -ForegroundColor Green
            Broadcast-EnvChange
        }
    }
}

Write-Host "`nPATH audit and cleanup completed." -ForegroundColor Green
