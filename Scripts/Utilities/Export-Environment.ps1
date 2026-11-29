<#
.SYNOPSIS
    Saves a complete snapshot of your workstation environment to Documents\WinToolbox-Reports\EnvBackups\EnvBackup_<date>\ :
      - User and machine environment variables (JSON + readable PATH lists)
      - Installed applications inventory (CSV) and an importable winget manifest (apps.json)
      - Hardware and OS system specs
    Companion script: Restore-Environment.ps1
#>
[CmdletBinding()]
param(
    [string]$OutDir
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

if (-not $OutDir) {
    $baseDir = if (Get-Command Get-ToolboxReportDir -ErrorAction SilentlyContinue) {
        Get-ToolboxReportDir 'EnvBackups'
    } else {
        [Environment]::GetFolderPath('MyDocuments')
    }
    $OutDir = Join-Path $baseDir ('EnvBackup_{0:yyyyMMdd_HHmm}' -f (Get-Date))
}

if (-not (Test-Path -LiteralPath $OutDir)) {
    New-Item -Path $OutDir -ItemType Directory -Force | Out-Null
}
Write-Host "Saving environment snapshot to: $OutDir`n" -ForegroundColor Cyan

# --- Environment variables ---
foreach ($scope in 'User', 'Machine') {
    $vars = [Environment]::GetEnvironmentVariables($scope)
    $vars.GetEnumerator() | Sort-Object Name | ForEach-Object {
        [pscustomobject]@{ Name = $_.Name; Value = [string]$_.Value }
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OutDir "env_$($scope.ToLower()).json") -Encoding UTF8

    $path = [Environment]::GetEnvironmentVariable('Path', $scope)
    if ($path) {
        ($path -split ';' | Where-Object { $_ }) | Set-Content -LiteralPath (Join-Path $OutDir "path_$($scope.ToLower()).txt") -Encoding UTF8
    }
    Write-Host "[+] $scope environment variables and PATH exported"
}

# --- Installed programs (from registry uninstall keys) ---
$keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'

Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName } |
    Select-Object DisplayName, DisplayVersion, Publisher, InstallDate |
    Sort-Object DisplayName -Unique |
    Export-Csv -LiteralPath (Join-Path $OutDir 'installed_programs.csv') -NoTypeInformation
Write-Host '[+] Installed applications catalog exported'

# --- winget export ---
if (Get-Command winget -ErrorAction SilentlyContinue) {
    winget export -o (Join-Path $OutDir 'apps.json') --accept-source-agreements *> $null
    winget list --accept-source-agreements 2>$null | Out-File (Join-Path $OutDir 'winget_list.txt') -Encoding utf8
    Write-Host '[+] winget export (apps.json) and package list generated'
} else {
    Write-Host '[-] winget CLI not available; skipped winget manifest' -ForegroundColor Yellow
}

# --- System specs ---
$os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
$cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
@(
    "Computer : $env:COMPUTERNAME"
    "OS       : $($os.Caption) $($os.Version)"
    "CPU      : $($cpu.Name)"
    "RAM GB   : $([math]::Round($os.TotalVisibleMemorySize / 1MB, 1))"
    "Exported : $(Get-Date)"
) | Set-Content -LiteralPath (Join-Path $OutDir 'system_info.txt') -Encoding UTF8
Write-Host '[+] Hardware and OS configuration summarized'

Write-Host "`nEnvironment backup completed successfully: $OutDir" -ForegroundColor Green
Write-Host 'To restore on a new machine, run: .\Scripts\Utilities\Restore-Environment.ps1' -ForegroundColor DarkGray
