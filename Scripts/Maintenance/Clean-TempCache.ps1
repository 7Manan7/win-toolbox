#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Clears temp files, Windows Update download cache, crash dumps, WER reports, browser caches,
    and the Recycle Bin, then accurately calculates and reports how much disk space was actually freed.
.NOTES
    Close your browsers first. Supports -WhatIf to preview estimated space without deleting anything.
    Use -SkipBrowsers to leave browser caches intact.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$SkipBrowsers
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

$isWhatIf = $WhatIfPreference -or $PSBoundParameters.ContainsKey('WhatIf')
$driveLetter = $env:SystemDrive.TrimEnd(':')
$driveBefore = (Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue).Free

$totalEstimated = 0
$totalFreed = 0

function Clean-Location([string]$Path, [string]$Label) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $res = Clear-DirectoryContents -Path $Path -Label $Label -WhatIf:$isWhatIf
    $script:totalEstimated += $res.EstimatedBytes
    $script:totalFreed     += $res.FreedBytes
}

Write-Host "`n=== Temporary Locations ===" -ForegroundColor Cyan
Clean-Location $env:TEMP 'User Temp'
Clean-Location "$env:SystemRoot\Temp" 'Windows Temp'
Clean-Location "$env:LOCALAPPDATA\Microsoft\Windows\INetCache" 'Internet Cache'
Clean-Location "$env:LOCALAPPDATA\CrashDumps" 'Crash Dumps'
Clean-Location "$env:ProgramData\Microsoft\Windows\WER\ReportQueue" 'Error Reports (Queue)'
Clean-Location "$env:ProgramData\Microsoft\Windows\WER\ReportArchive" 'Error Reports (Archive)'

Write-Host "`n=== Windows Update Cache ===" -ForegroundColor Cyan
$svcs = 'wuauserv', 'bits' | Where-Object { (Get-Service $_ -ErrorAction SilentlyContinue).Status -eq 'Running' }
if (-not $isWhatIf) {
    $svcs | ForEach-Object { Stop-Service $_ -Force -ErrorAction SilentlyContinue }
}
Clean-Location "$env:SystemRoot\SoftwareDistribution\Download" 'Windows Update Downloads'
if (-not $isWhatIf) {
    $svcs | ForEach-Object { Start-Service $_ -ErrorAction SilentlyContinue }
}

if (-not $SkipBrowsers) {
    Write-Host "`n=== Browser Caches ===" -ForegroundColor Cyan
    $chromium = [ordered]@{
        'Chrome' = "$env:LOCALAPPDATA\Google\Chrome\User Data"
        'Edge'   = "$env:LOCALAPPDATA\Microsoft\Edge\User Data"
        'Brave'  = "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data"
    }
    foreach ($b in $chromium.GetEnumerator()) {
        if (-not (Test-Path -LiteralPath $b.Value)) { continue }
        $profiles = Get-ChildItem -LiteralPath $b.Value -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' }
        foreach ($p in $profiles) {
            foreach ($sub in 'Cache', 'Code Cache', 'GPUCache') {
                $targetPath = Join-Path $p.FullName $sub
                Clean-Location $targetPath "$($b.Key) / $($p.Name) / $sub"
            }
        }
    }
    $ff = "$env:LOCALAPPDATA\Mozilla\Firefox\Profiles"
    if (Test-Path -LiteralPath $ff) {
        Get-ChildItem -LiteralPath $ff -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            Clean-Location (Join-Path $_.FullName 'cache2') "Firefox / $($_.Name)"
        }
    }
}

Write-Host "`n=== Recycle Bin ===" -ForegroundColor Cyan
if ($isWhatIf) {
    Write-Host '  [WhatIf] Recycle Bin                              ~Pending Empty' -ForegroundColor DarkGray
} else {
    if ($PSCmdlet.ShouldProcess('Recycle Bin', 'Empty')) {
        Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        Write-Host '  [+] Recycle Bin emptied'
    }
}

$driveAfter = (Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue).Free
$driveFreed = if ($driveBefore -and $driveAfter) { [math]::Max(0, ($driveAfter - $driveBefore)) } else { $totalFreed }

if ($isWhatIf) {
    Write-Host ("`n[WhatIf] Estimated space reclaimable: {0}" -f (Format-Size $totalEstimated)) -ForegroundColor Yellow
} else {
    $displayFreed = [math]::Max($totalFreed, $driveFreed)
    Write-Host ("`nFree space gained on {0}: {1}" -f $env:SystemDrive, (Format-Size $displayFreed)) -ForegroundColor Green
}
