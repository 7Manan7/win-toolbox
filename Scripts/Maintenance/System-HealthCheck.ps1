#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Runs disk health check, DISM RestoreHealth, SFC integrity scan and an online CHKDSK scan,
    logging everything to a timestamped file in Documents\WinToolbox-Reports\HealthCheck\.
    Takes 10-40 minutes depending on hardware.
#>
[CmdletBinding()]
param(
    [switch]$SkipChkdsk
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

$reportDir = if (Get-Command Get-ToolboxReportDir -ErrorAction SilentlyContinue) {
    Get-ToolboxReportDir 'HealthCheck'
} else {
    [Environment]::GetFolderPath('MyDocuments')
}
$log = Join-Path $reportDir ('HealthCheck_{0:yyyyMMdd_HHmm}.log' -f (Get-Date))
Write-Host "Logging output to: $log`n" -ForegroundColor Cyan

function Run-Step([string]$Title, [scriptblock]$Block) {
    $bar = '=' * 60
    "$bar`n$Title  [$(Get-Date -Format 'HH:mm:ss')]`n$bar" | Tee-Object -FilePath $log -Append
    & $Block 2>&1 | Tee-Object -FilePath $log -Append
    '' | Tee-Object -FilePath $log -Append
}

Run-Step '1/4  Physical Disk Health' {
    Get-PhysicalDisk | Select-Object FriendlyName, MediaType, HealthStatus, OperationalStatus,
        @{n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB) } } | Format-Table -AutoSize | Out-String
}

Run-Step '2/4  DISM - Component Store Health Restoration' {
    dism.exe /Online /Cleanup-Image /RestoreHealth
}

Run-Step '3/4  SFC - System File Checker' {
    $old = [Console]::OutputEncoding
    [Console]::OutputEncoding = [Text.Encoding]::Unicode   # sfc writes UTF-16
    sfc.exe /scannow
    [Console]::OutputEncoding = $old
}

if (-not $SkipChkdsk) {
    Run-Step "4/4  CHKDSK Online Read Scan ($env:SystemDrive)" {
        chkdsk.exe $env:SystemDrive /scan
    }
}

Write-Host "`nDiagnostics complete. Full log saved to: $log" -ForegroundColor Green
Write-Host 'SFC engine details: %windir%\Logs\CBS\CBS.log' -ForegroundColor DarkGray
