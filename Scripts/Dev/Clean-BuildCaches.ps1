<#
.SYNOPSIS
    Cleans developer build and package caches to reclaim disk space or fix stale/corrupt dependencies.
    Supports Maven, Gradle, npm/pnpm/yarn, pip/uv, NuGet, and Docker build cache.
.PARAMETER Mode
    1 = Maven SNAPSHOT artifacts
    2 = Maven failed-download markers (*.lastUpdated)
    3 = Maven: wipe entire local repository
    4 = Gradle: wipe caches (stops daemon first)
    5 = Node package caches (npm, pnpm, yarn)
    6 = Python caches (pip, uv)
    7 = NuGet package cache
    8 = Docker build cache (docker builder prune)
    9 = Quick Clean (Maven 1+2, Gradle, Node, Python)
    All = All supported caches
    Leave empty for an interactive menu.
#>
[CmdletBinding()]
param(
    [ValidateSet('', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'All')]
    [string]$Mode = ''
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

$m2Repo     = Join-Path $env:USERPROFILE '.m2\repository'
$gradleHome = if ($env:GRADLE_USER_HOME) { $env:GRADLE_USER_HOME } else { Join-Path $env:USERPROFILE '.gradle' }
$npmCache   = Join-Path $env:LOCALAPPDATA 'npm-cache'
$pnpmStore  = Join-Path $env:LOCALAPPDATA 'pnpm\store'
$yarnCache  = Join-Path $env:LOCALAPPDATA 'Yarn\Cache'
$pipCache   = Join-Path $env:LOCALAPPDATA 'pip\cache'
$uvCache    = Join-Path $env:LOCALAPPDATA 'uv\cache'
$nugetCache = Join-Path $env:USERPROFILE '.nuget\packages'

function Clear-MavenSnapshots {
    if (-not (Test-Path -LiteralPath $m2Repo)) { Write-Host 'No Maven repository found.' -ForegroundColor DarkGray; return }
    Write-Host 'Removing SNAPSHOT artifacts from Maven repo...' -ForegroundColor Cyan
    $dirs = @(Get-ChildItem -LiteralPath $m2Repo -Directory -Recurse -Filter '*-SNAPSHOT' -ErrorAction SilentlyContinue)
    $freed = 0
    foreach ($d in $dirs) {
        if (Test-Path -LiteralPath $d.FullName) {
            $freed += Get-DirSize -Path $d.FullName
            Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Host ("  Removed {0} SNAPSHOT folders, ~{1}" -f $dirs.Count, (Format-Size $freed)) -ForegroundColor Green
}

function Clear-MavenFailedMarkers {
    if (-not (Test-Path -LiteralPath $m2Repo)) { return }
    Write-Host 'Removing failed-download markers (*.lastUpdated)...' -ForegroundColor Cyan
    $files = @(Get-ChildItem -LiteralPath $m2Repo -Recurse -Force -File -Filter '*.lastUpdated' -ErrorAction SilentlyContinue)
    $files | Remove-Item -Force -ErrorAction SilentlyContinue
    Write-Host "  Removed $($files.Count) marker files." -ForegroundColor Green
}

function Clear-MavenAll {
    if (-not (Test-Path -LiteralPath $m2Repo)) { Write-Host 'No Maven repository found.' -ForegroundColor DarkGray; return }
    $size = Get-DirSize -Path $m2Repo
    $a = Read-Host ("Delete the ENTIRE Maven repository ({0})? Everything will re-download on next build. Type YES" -f (Format-Size $size))
    if ($a -ceq 'YES') {
        Remove-Item -LiteralPath $m2Repo -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "  Freed ~$(Format-Size $size)" -ForegroundColor Green
    } else {
        Write-Host '  Skipped.' -ForegroundColor DarkGray
    }
}

function Clear-GradleCaches {
    if (-not (Test-Path -LiteralPath $gradleHome)) { Write-Host 'No Gradle home found.' -ForegroundColor DarkGray; return }
    Write-Host 'Clearing Gradle caches...' -ForegroundColor Cyan
    if (Get-Command gradle -ErrorAction SilentlyContinue) { gradle --stop *> $null }
    $freed = 0
    foreach ($sub in 'caches', 'daemon') {
        $p = Join-Path $gradleHome $sub
        if (Test-Path -LiteralPath $p) {
            $freed += Get-DirSize -Path $p
            Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Host "  Freed ~$(Format-Size $freed) (wrapper distributions kept)." -ForegroundColor Green
}

function Clear-NodeCaches {
    Write-Host 'Clearing Node.js package caches (npm, pnpm, yarn)...' -ForegroundColor Cyan
    $freed = 0
    foreach ($entry in @(
        @{ Name = 'npm cache'; Path = $npmCache },
        @{ Name = 'pnpm store'; Path = $pnpmStore },
        @{ Name = 'Yarn cache'; Path = $yarnCache }
    )) {
        if (Test-Path -LiteralPath $entry.Path) {
            $s = Get-DirSize -Path $entry.Path
            $freed += $s
            Get-ChildItem -LiteralPath $entry.Path -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host ("  {0,-14}: freed ~{1}" -f $entry.Name, (Format-Size $s))
        }
    }
    if (Get-Command npm -ErrorAction SilentlyContinue) {
        npm cache clean --force *> $null
    }
    Write-Host "  Total Node caches freed: ~$(Format-Size $freed)" -ForegroundColor Green
}

function Clear-PythonCaches {
    Write-Host 'Clearing Python package caches (pip, uv)...' -ForegroundColor Cyan
    $freed = 0
    foreach ($entry in @(
        @{ Name = 'pip cache'; Path = $pipCache },
        @{ Name = 'uv cache';  Path = $uvCache }
    )) {
        if (Test-Path -LiteralPath $entry.Path) {
            $s = Get-DirSize -Path $entry.Path
            $freed += $s
            Get-ChildItem -LiteralPath $entry.Path -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host ("  {0,-14}: freed ~{1}" -f $entry.Name, (Format-Size $s))
        }
    }
    Write-Host "  Total Python caches freed: ~$(Format-Size $freed)" -ForegroundColor Green
}

function Clear-NugetCaches {
    Write-Host 'Clearing NuGet package cache...' -ForegroundColor Cyan
    if (Test-Path -LiteralPath $nugetCache) {
        $size = Get-DirSize -Path $nugetCache
        Get-ChildItem -LiteralPath $nugetCache -Force -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "  NuGet global cache freed: ~$(Format-Size $size)" -ForegroundColor Green
    } elseif (Get-Command dotnet -ErrorAction SilentlyContinue) {
        dotnet nuget locals all --clear *> $null
        Write-Host "  Cleared NuGet locals via dotnet CLI." -ForegroundColor Green
    } else {
        Write-Host '  No NuGet cache directory found.' -ForegroundColor DarkGray
    }
}

function Clear-DockerBuildCache {
    Write-Host 'Checking Docker build cache...' -ForegroundColor Cyan
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        docker info *> $null
        if ($LASTEXITCODE -eq 0) {
            docker builder prune -f
            Write-Host '  Docker build cache pruned.' -ForegroundColor Green
        } else {
            Write-Host '  Docker daemon is not running.' -ForegroundColor Yellow
        }
    } else {
        Write-Host '  Docker CLI not installed.' -ForegroundColor DarkGray
    }
}

if (-not $Mode) {
    Write-Host '======================================================' -ForegroundColor Cyan
    Write-Host '             Developer Build Cache Cleaner            ' -ForegroundColor Cyan
    Write-Host '======================================================' -ForegroundColor Cyan
    if (Test-Path -LiteralPath $m2Repo)     { Write-Host ("  Maven repo  : {0}" -f (Format-Size (Get-DirSize -Path $m2Repo))) }
    if (Test-Path -LiteralPath $gradleHome) { Write-Host ("  Gradle home : {0}" -f (Format-Size (Get-DirSize -Path $gradleHome))) }
    if (Test-Path -LiteralPath $npmCache)   { Write-Host ("  npm cache   : {0}" -f (Format-Size (Get-DirSize -Path $npmCache))) }
    if (Test-Path -LiteralPath $pipCache)   { Write-Host ("  pip cache   : {0}" -f (Format-Size (Get-DirSize -Path $pipCache))) }
    if (Test-Path -LiteralPath $nugetCache) { Write-Host ("  NuGet cache : {0}" -f (Format-Size (Get-DirSize -Path $nugetCache))) }

    Write-Host @'

  1) Maven: remove SNAPSHOT artifacts
  2) Maven: remove failed-download markers (*.lastUpdated)
  3) Maven: wipe entire local repository
  4) Gradle: wipe daemon & dependency caches
  5) Node.js: clean npm, pnpm & Yarn caches
  6) Python: clean pip & uv caches
  7) .NET: clean NuGet global cache
  8) Docker: prune builder cache
  9) Quick Clean (1 + 2 + 4 + 5 + 6)
  All) Clean all developer caches
'@
    $Mode = (Read-Host 'Choose [1-9, All]').Trim()
}

switch ($Mode) {
    '1'   { Clear-MavenSnapshots }
    '2'   { Clear-MavenFailedMarkers }
    '3'   { Clear-MavenAll }
    '4'   { Clear-GradleCaches }
    '5'   { Clear-NodeCaches }
    '6'   { Clear-PythonCaches }
    '7'   { Clear-NugetCaches }
    '8'   { Clear-DockerBuildCache }
    '9'   {
        Clear-MavenSnapshots
        Clear-MavenFailedMarkers
        Clear-GradleCaches
        Clear-NodeCaches
        Clear-PythonCaches
    }
    'All' {
        Clear-MavenSnapshots
        Clear-MavenFailedMarkers
        Clear-GradleCaches
        Clear-NodeCaches
        Clear-PythonCaches
        Clear-NugetCaches
        Clear-DockerBuildCache
    }
    default { Write-Host 'Nothing selected.' -ForegroundColor DarkGray }
}
