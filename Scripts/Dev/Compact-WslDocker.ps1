#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Compacts WSL2 and Docker VHDX virtual hard disks to reclaim unused host disk space.
    Shuts down WSL2, finds ext4.vhdx / docker_data.vhdx files, and compacts them using
    Optimize-VHD (Hyper-V) or diskpart (Windows Home/Standard fallback).
.PARAMETER Path
    Direct path to a specific .vhdx file to compact. If omitted, scans standard WSL/Docker locations.
.PARAMETER DockerPrune
    Runs Docker system & builder cache pruning before compacting virtual disks.
.EXAMPLE
    .\Compact-WslDocker.ps1
    .\Compact-WslDocker.ps1 -DockerPrune
    .\Compact-WslDocker.ps1 -Path "C:\WSL\Ubuntu\ext4.vhdx"
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$Path,
    [switch]$DockerPrune
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

# 1. Optional Docker Pruning
if ($DockerPrune) {
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        Write-Host "Running Docker build cache and system prune..." -ForegroundColor Cyan
        try {
            docker builder prune -a -f
            docker system prune -f
            Write-Host "Docker cache pruned." -ForegroundColor Green
        } catch {
            Write-Warning "Docker pruning encountered an issue: $($_.Exception.Message)"
        }
    } else {
        Write-Host "Docker CLI not detected; skipping Docker prune." -ForegroundColor DarkGray
    }
}

# 2. Discover Virtual Hard Disks
$targetVDisks = @()

if ($Path) {
    if (Test-Path -LiteralPath $Path) {
        $targetVDisks += (Get-Item -LiteralPath $Path)
    } else {
        Write-Host "Specified VHDX path does not exist: $Path" -ForegroundColor Red
        return
    }
} else {
    Write-Host "Searching for WSL2 and Docker virtual disks (ext4.vhdx)..." -ForegroundColor Cyan
    
    $searchRoots = @(
        "$env:LOCALAPPDATA\Packages",
        "$env:LOCALAPPDATA\Docker\wsl",
        "$env:USERPROFILE\.wsl"
    )

    foreach ($root in $searchRoots) {
        if (Test-Path -LiteralPath $root) {
            $found = Get-ChildItem -LiteralPath $root -Recurse -Filter '*.vhdx' -File -ErrorAction SilentlyContinue |
                     Where-Object { $_.Name -match '(?i)(ext4|docker_data|disk)\.vhdx' }
            if ($found) {
                $targetVDisks += $found
            }
        }
    }
}

if ($targetVDisks.Count -eq 0) {
    Write-Host "No WSL2 or Docker virtual hard disks (.vhdx) found." -ForegroundColor Yellow
    return
}

Write-Host "`nFound $($targetVDisks.Count) virtual disk(s):" -ForegroundColor Yellow
for ($i = 0; $i -lt $targetVDisks.Count; $i++) {
    $v = $targetVDisks[$i]
    $sizeFormatted = if (Get-Command Format-Size -ErrorAction SilentlyContinue) { Format-Size $v.Length } else { "$([math]::Round($v.Length / 1GB, 2)) GB" }
    Write-Host (" [{0}] {1} ({2})" -f ($i + 1), $v.FullName, $sizeFormatted)
}

# 3. Shutdown WSL2 to release disk locks
Write-Host "`nShutting down WSL2 instances..." -ForegroundColor Cyan
if (Get-Command wsl.exe -ErrorAction SilentlyContinue) {
    & wsl.exe --shutdown
    Start-Sleep -Seconds 3
}

# 4. Compact each VHDX
$hasOptimizeVhd = (Get-Command Optimize-VHD -ErrorAction SilentlyContinue) -ne $null
$totalReclaimed = 0

foreach ($vdisk in $targetVDisks) {
    $filePath = $vdisk.FullName
    $beforeSize = (Get-Item -LiteralPath $filePath).Length
    $beforeStr = if (Get-Command Format-Size -ErrorAction SilentlyContinue) { Format-Size $beforeSize } else { "$([math]::Round($beforeSize / 1GB, 2)) GB" }

    Write-Host "`n>>> Processing: $filePath" -ForegroundColor Cyan
    Write-Host "    Current Size: $beforeStr"

    if ($PSCmdlet.ShouldProcess($filePath, "Compact virtual disk")) {
        if ($hasOptimizeVhd) {
            Write-Host "    Using Hyper-V Optimize-VHD engine..." -ForegroundColor DarkGray
            try {
                Optimize-VHD -Path $filePath -Mode Full -ErrorAction Stop
            } catch {
                Write-Warning "Optimize-VHD failed: $($_.Exception.Message). Falling back to diskpart..."
                $hasOptimizeVhd = $false
            }
        }

        if (-not $hasOptimizeVhd) {
            Write-Host "    Using diskpart engine..." -ForegroundColor DarkGray
            $tmpScript = [System.IO.Path]::GetTempFileName()
            $diskpartCmds = @"
select vdisk file="$filePath"
attach vdisk readonly
compact vdisk
detach vdisk
"@
            [System.IO.File]::WriteAllText($tmpScript, $diskpartCmds)

            try {
                $dpOut = & diskpart.exe /s $tmpScript 2>&1
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "Diskpart reported an exit code: $LASTEXITCODE" -ForegroundColor Yellow
                }
            }
            finally {
                Remove-Item -LiteralPath $tmpScript -Force -ErrorAction SilentlyContinue
            }
        }

        $afterSize = (Get-Item -LiteralPath $filePath).Length
        $afterStr = if (Get-Command Format-Size -ErrorAction SilentlyContinue) { Format-Size $afterSize } else { "$([math]::Round($afterSize / 1GB, 2)) GB" }
        $reclaimed = [math]::Max(0, ($beforeSize - $afterSize))
        $totalReclaimed += $reclaimed
        $reclaimedStr = if (Get-Command Format-Size -ErrorAction SilentlyContinue) { Format-Size $reclaimed } else { "$([math]::Round($reclaimed / 1GB, 2)) GB" }

        Write-Host "    Finished: $afterStr (Reclaimed: $reclaimedStr)" -ForegroundColor Green
    }
}

$totalStr = if (Get-Command Format-Size -ErrorAction SilentlyContinue) { Format-Size $totalReclaimed } else { "$([math]::Round($totalReclaimed / 1GB, 2)) GB" }
Write-Host "`n=== Summary ===" -ForegroundColor Cyan
Write-Host "Total disk space reclaimed across virtual disks: $totalStr" -ForegroundColor Green
