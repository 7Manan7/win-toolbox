#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Checks for and installs Windows updates using the native Windows Update Agent COM API.
    Zero external dependencies or NuGet/PSGallery modules required.
.PARAMETER ListOnly
    Only list available updates without installing.
.PARAMETER AutoReboot
    Reboot automatically if an installed update requires it.
#>
[CmdletBinding()]
param(
    [switch]$ListOnly,
    [switch]$AutoReboot
)

Write-Host "Initializing Windows Update Agent..." -ForegroundColor Cyan
try {
    $session = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
    $searcher = $session.CreateUpdateSearcher()
}
catch {
    Write-Host "Failed to access Windows Update service: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Ensure the Windows Update service (wuauserv) is running and this script is executed as Administrator." -ForegroundColor Yellow
    return
}

$searcher.ServerSelection = 0 # Default / Windows Update
Write-Host "Searching for applicable updates..." -ForegroundColor Cyan

try {
    $searchResult = $searcher.Search("IsInstalled=0 and Type='Software' and IsHidden=0")
}
catch {
    Write-Host "Update search failed: $($_.Exception.Message)" -ForegroundColor Red
    return
}

$updates = $searchResult.Updates
if ($updates.Count -eq 0) {
    Write-Host "Windows is completely up to date. No pending updates found." -ForegroundColor Green
    return
}

Write-Host "`nFound $($updates.Count) available update(s):" -ForegroundColor Yellow
$updateCollection = New-Object -ComObject Microsoft.Update.UpdateColl

for ($i = 0; $i -lt $updates.Count; $i++) {
    $u = $updates.Item($i)
    $kbList = @($u.KBArticleIDs | ForEach-Object { "KB$_" })
    $kb = if ($kbList.Count) { $kbList -join ', ' } else { 'N/A' }
    $sizeMB = [math]::Round($u.MaxDownloadSize / 1MB, 1)
    Write-Host (" [{0,2}] {1,-12} {2,8} MB  {3}" -f ($i + 1), $kb, $sizeMB, $u.Title)
    $updateCollection.Add($u) | Out-Null
}

if ($ListOnly) { return }

$ans = Read-Host "`nInstall $($updates.Count) update(s)? [y/N]"
if ($ans -notmatch '^[Yy]') {
    Write-Host "Installation cancelled." -ForegroundColor Yellow
    return
}

# 1. Download Updates
Write-Host "`nDownloading updates..." -ForegroundColor Cyan
$downloader = $session.CreateUpdateDownloader()
$downloader.Updates = $updateCollection
try {
    $downloadResult = $downloader.Download()
}
catch {
    Write-Host "Download failed: $($_.Exception.Message)" -ForegroundColor Red
    return
}

# 2. Install Updates
Write-Host "Installing updates..." -ForegroundColor Cyan
$installer = $session.CreateUpdateInstaller()
$installer.Updates = $updateCollection
try {
    $installResult = $installer.Install()
}
catch {
    Write-Host "Installation failed: $($_.Exception.Message)" -ForegroundColor Red
    return
}

$rebootNeeded = $installResult.RebootRequired
Write-Host "`nInstallation finished with ResultCode: $($installResult.ResultCode)" -ForegroundColor Green

if ($rebootNeeded) {
    Write-Host "`nA system restart is REQUIRED to finish applying updates." -ForegroundColor Yellow
    if ($AutoReboot) {
        Write-Host "AutoReboot is active. Restarting system..." -ForegroundColor Red
        Restart-Computer -Force
    } else {
        $r = Read-Host "Restart now? [y/N]"
        if ($r -match '^[Yy]') {
            Restart-Computer -Force
        } else {
            Write-Host "Please restart Windows to complete the update installation." -ForegroundColor Yellow
        }
    }
} else {
    Write-Host "No restart required." -ForegroundColor Green
}
