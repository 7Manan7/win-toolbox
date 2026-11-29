<#
.SYNOPSIS
    Finds duplicate files (same content, compared by SHA-256) under a folder, reports wasted space,
    saves a CSV report to Documents\WinToolbox-Reports\Duplicates\, and can optionally send extra copies
    to the Recycle Bin (the oldest copy in each group is kept). Nothing is deleted without confirmation.
.PARAMETER Path
    Folder to scan.
.PARAMETER MinSizeMB
    Ignore files smaller than this size (default 1 MB).
#>
[CmdletBinding()]
param(
    [string]$Path,
    [double]$MinSizeMB = 1
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

if (-not $Path) { $Path = Read-Host 'Folder to scan' }
if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
    Write-Host 'Folder not found.' -ForegroundColor Red
    return
}

Write-Host 'Scanning files...' -ForegroundColor Cyan
$minBytes = $MinSizeMB * 1MB
$files = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Length -ge $minBytes })

# Only files that share an exact size can be duplicates
$candidates = @($files | Group-Object Length | Where-Object Count -gt 1 | ForEach-Object { $_.Group })
Write-Host "$($files.Count) files scanned, $($candidates.Count) candidate files share size and need hashing."

$i = 0
$hashed = foreach ($f in $candidates) {
    $i++
    try { Write-Progress -Activity 'Computing SHA-256 checksums' -Status $f.Name -PercentComplete (100 * $i / [math]::Max(1, $candidates.Count)) } catch { }
    try {
        [pscustomobject]@{
            Hash = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
            File = $f
        }
    }
    catch { }
}
try { Write-Progress -Activity 'Computing SHA-256 checksums' -Completed } catch { }

$groups = @($hashed | Group-Object Hash | Where-Object Count -gt 1)
if ($groups.Count -eq 0) {
    Write-Host "`nNo duplicate files found." -ForegroundColor Green
    return
}

$report = @()
$wasted = 0
$n = 0
foreach ($g in $groups) {
    $n++
    $sorted = @($g.Group | Sort-Object { $_.File.LastWriteTime })
    $size = $sorted[0].File.Length
    $wasted += $size * ($sorted.Count - 1)
    Write-Host ("`nGroup {0}  ({1:N1} MB each, {2} copies)" -f $n, ($size / 1MB), $sorted.Count) -ForegroundColor Cyan
    for ($k = 0; $k -lt $sorted.Count; $k++) {
        $tag = if ($k -eq 0) { 'KEEP  ' } else { 'dupe  ' }
        Write-Host ("  {0} {1}   [{2:yyyy-MM-dd HH:mm}]" -f $tag, $sorted[$k].File.FullName, $sorted[$k].File.LastWriteTime) -ForegroundColor $(if ($k -eq 0) { 'Green' } else { 'Gray' })
        $report += [pscustomobject]@{
            Group    = $n
            Action   = $tag.Trim()
            SizeMB   = [math]::Round($size / 1MB, 2)
            Modified = $sorted[$k].File.LastWriteTime
            Path     = $sorted[$k].File.FullName
        }
    }
}

$reportDir = if (Get-Command Get-ToolboxReportDir -ErrorAction SilentlyContinue) {
    Get-ToolboxReportDir 'Duplicates'
} else {
    [Environment]::GetFolderPath('MyDocuments')
}
$csv = Join-Path $reportDir ('Duplicates_{0:yyyyMMdd_HHmmss}.csv' -f (Get-Date))

$report | Export-Csv -LiteralPath $csv -NoTypeInformation
Write-Host ("`nFound {0} duplicate groups. Estimated reclaimable: {1:N2} GB." -f $groups.Count, ($wasted / 1GB)) -ForegroundColor Green
Write-Host "Report saved to: $csv" -ForegroundColor Cyan

$ans = Read-Host "`nSend duplicate copies to Recycle Bin (oldest copy kept)? Type DELETE to confirm, Enter to skip"
if ($ans -ceq 'DELETE') {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $count = 0
    foreach ($row in ($report | Where-Object Action -eq 'dupe')) {
        try {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($row.Path, 'OnlyErrorDialogs', 'SendToRecycleBin')
            $count++
        }
        catch {
            Write-Host "Could not recycle: $($row.Path) - $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
    Write-Host "Moved $count duplicate file(s) to the Recycle Bin." -ForegroundColor Green
} else {
    Write-Host 'No files were deleted.' -ForegroundColor DarkGray
}
