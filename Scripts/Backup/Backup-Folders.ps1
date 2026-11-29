<#
.SYNOPSIS
    Backs up your important folders to another drive/partition using robocopy, with a dated log.
    Default mode only copies new/changed files (never deletes anything in the backup).
    -Mirror makes the backup an exact copy, DELETING files from the backup that no longer exist in the source.
.EXAMPLE
    .\Backup-Folders.ps1 -Destination E:\Backups
.NOTES
    Auto-detects available backup drives and standard folders. Loads overrides from config.local.json if present.
#>
[CmdletBinding()]
param(
    [string[]]$Sources,
    [string]$Destination,
    [switch]$Mirror
)

# Load shared toolbox module
$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

# ------------ config & defaults ------------
$cfg = if (Get-Command Get-ToolboxConfig -ErrorAction SilentlyContinue) { Get-ToolboxConfig 'Backup' } else { $null }

# Auto-detect secondary backup drive if present; otherwise fallback to system drive
$backupDrive = (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue |
    Where-Object { $_.DeviceID -ne $env:SystemDrive } | Select-Object -First 1).DeviceID
if (-not $backupDrive) { $backupDrive = $env:SystemDrive }

$DefaultDestination = if ($cfg -and $cfg.Destination) {
    $cfg.Destination
} else {
    Join-Path $backupDrive 'Backups'
}

$myDocs = [Environment]::GetFolderPath('MyDocuments')
$desktop = [Environment]::GetFolderPath('Desktop')
$rawCandidates = @()

if ($cfg -and $cfg.Sources -and $cfg.Sources.Count -gt 0) {
    $rawCandidates = @($cfg.Sources)
} else {
    $rawCandidates = @(
        $myDocs,
        $desktop,
        (Join-Path $HOME 'Projects')
    )
}

# Deduplicate and remove nested child paths (e.g., skip Documents\Projects if MyDocuments is included)
$validSources = @($rawCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique)
$prunedSources = @()
foreach ($src in $validSources) {
    $isNested = $false
    foreach ($other in $validSources) {
        if ($other -and ($other.TrimEnd('\', '/') -ne $src.TrimEnd('\', '/'))) {
            $parentPrefix = $other.TrimEnd('\', '/') + '\'
            if ($src.StartsWith($parentPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                $isNested = $true
                break
            }
        }
    }
    if (-not $isNested) {
        $prunedSources += $src
    }
}

$DefaultSources = if ($prunedSources.Count -gt 0) { $prunedSources } else { @($myDocs) }

$ExcludeDirs = if ($cfg -and $cfg.ExcludeDirs -and $cfg.ExcludeDirs.Count -gt 0) {
    @($cfg.ExcludeDirs)
} else {
    @('node_modules', 'target', 'build', '.gradle', '.idea', '$RECYCLE.BIN', 'System Volume Information')
}

if (-not $PSBoundParameters.ContainsKey('Mirror') -and $cfg -and $cfg.Mirror) {
    $Mirror = [bool]$cfg.Mirror
}
# --------------------------------------------

if (-not $Sources -or $Sources.Count -eq 0) { $Sources = $DefaultSources }
if (-not $Destination) {
    $d = Read-Host "Backup destination [$DefaultDestination]"
    $Destination = if ($d) { $d } else { $DefaultDestination }
}

$qual = Split-Path -Qualifier $Destination -ErrorAction SilentlyContinue
if (-not $qual -or -not (Test-Path -LiteralPath "$qual\")) {
    Write-Host "Destination drive not available: $Destination" -ForegroundColor Red
    return
}

Write-Host "`nSources:" -ForegroundColor Cyan
$Sources | ForEach-Object { Write-Host "  $_" }
Write-Host "Destination: $Destination"
Write-Host ("Mode: {0}" -f $(if ($Mirror) { 'MIRROR (deletes extra files in backup)' } else { 'Copy new/changed files only' }))
Write-Host "Skipping folders named: $($ExcludeDirs -join ', ')`n"

if ($Mirror) {
    $c = Read-Host 'Mirror mode will DELETE files in the backup that are gone from the source. Type YES to continue'
    if ($c -cne 'YES') { Write-Host 'Cancelled.'; return }
}

# Standardized report location
$reportDir = if (Get-Command Get-ToolboxReportDir -ErrorAction SilentlyContinue) {
    Get-ToolboxReportDir 'Backups'
} else {
    Join-Path $Destination '_logs'
}
if (-not (Test-Path -LiteralPath $reportDir)) { New-Item -ItemType Directory -Path $reportDir -Force | Out-Null }
$log = Join-Path $reportDir ('Backup_{0:yyyyMMdd_HHmmss}.log' -f (Get-Date))

$failed = 0
foreach ($src in $Sources) {
    if (-not (Test-Path -LiteralPath $src)) {
        Write-Host "Skipping (not found): $src" -ForegroundColor Yellow
        continue
    }
    $name = Split-Path $src -Leaf
    if (-not $name) { $name = ($src -replace '[:\\]', '') + '_drive' }
    $dst = Join-Path $Destination $name

    Write-Host ">>> $src  ->  $dst" -ForegroundColor Cyan
    $modeFlag = if ($Mirror) { '/MIR' } else { '/E' }
    $roboArgs = @($src, $dst, $modeFlag, '/R:2', '/W:2', '/MT:8', '/XJ', '/FFT', '/NP', "/LOG+:$log", '/TEE', '/XD') + $ExcludeDirs
    & robocopy.exe @roboArgs | Out-Null

    if ($LASTEXITCODE -ge 8) {
        $failed++
        Write-Host "    Finished with errors (robocopy code $LASTEXITCODE)" -ForegroundColor Red
    } else {
        Write-Host "    OK (robocopy code $LASTEXITCODE)" -ForegroundColor Green
    }
}

Write-Host "`nBackup complete. Log: $log" -ForegroundColor $(if ($failed) { 'Yellow' } else { 'Green' })
