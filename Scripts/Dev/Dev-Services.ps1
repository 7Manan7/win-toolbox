<#
.SYNOPSIS
    Starts / stops / shows status of your local dev services: database Windows services
    (MySQL, PostgreSQL, Redis, MongoDB) and Docker containers.
.EXAMPLE
    .\Dev-Services.ps1 -Action start
    .\Dev-Services.ps1 -Action status
.NOTES
    Does not require Administrator rights for checking status or managing Docker containers.
    Starting/stopping Windows services requires elevation and will display an elevation notice.
    Configurable via config.local.json.
#>
[CmdletBinding()]
param(
    [ValidateSet('start', 'stop', 'status')]
    [string]$Action
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

# ------------ config & defaults ------------
$cfg = if (Get-Command Get-ToolboxConfig -ErrorAction SilentlyContinue) { Get-ToolboxConfig 'DevServices' } else { $null }

$ServicePatterns = if ($cfg -and $cfg.ServicePatterns -and $cfg.ServicePatterns.Count -gt 0) {
    @($cfg.ServicePatterns)
} else {
    @('MySQL*', 'postgresql*', 'Redis*', 'MongoDB*')
}

$Containers = if ($cfg -and $cfg.Containers) { @($cfg.Containers) } else { @() }

$DockerDesktop = if ($cfg -and $cfg.DockerDesktopPath) {
    $cfg.DockerDesktopPath
} else {
    "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe"
}
# --------------------------------------------

if (-not $Action) {
    $a = (Read-Host 'Action [start/stop/status]').Trim().ToLower()
    if ($a -notin 'start', 'stop', 'status') { Write-Host 'Invalid action.' -ForegroundColor Red; return }
    $Action = $a
}

$isAdmin = if (Get-Command Test-IsAdmin -ErrorAction SilentlyContinue) { Test-IsAdmin } else {
    [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent().IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ---- Windows services ----
Write-Host "`n=== Windows Services ===" -ForegroundColor Cyan
$svcs = @(Get-Service -Name $ServicePatterns -ErrorAction SilentlyContinue)

if ($svcs.Count -eq 0) {
    Write-Host 'No matching services installed.' -ForegroundColor DarkGray
} else {
    if ($Action -in 'start', 'stop' -and -not $isAdmin) {
        Write-Warning "Starting or stopping Windows services requires Administrator privileges."
        Write-Host "Hint: Relaunch via 'launch.bat' elevated or use 'Invoke-SelfElevate'." -ForegroundColor Yellow
    }

    foreach ($s in $svcs) {
        try {
            switch ($Action) {
                'start' {
                    if ($s.Status -ne 'Running') {
                        if ($isAdmin) {
                            Start-Service -Name $s.Name -ErrorAction Stop
                            Write-Host "  Started service: $($s.Name)" -ForegroundColor Green
                        } else {
                            Write-Host "  Skipped starting $($s.Name) (requires admin elevation)" -ForegroundColor Yellow
                        }
                    }
                }
                'stop' {
                    if ($s.Status -ne 'Stopped') {
                        if ($isAdmin) {
                            Stop-Service -Name $s.Name -Force -ErrorAction Stop
                            Write-Host "  Stopped service: $($s.Name)" -ForegroundColor Green
                        } else {
                            Write-Host "  Skipped stopping $($s.Name) (requires admin elevation)" -ForegroundColor Yellow
                        }
                    }
                }
            }
        }
        catch {
            Write-Host "  Could not $Action $($s.Name): $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    Get-Service -Name $ServicePatterns -ErrorAction SilentlyContinue | Format-Table Name, Status, StartType -AutoSize
}

# ---- Docker ----
Write-Host "`n=== Docker Containers ===" -ForegroundColor Cyan
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Host 'Docker CLI not found in PATH.' -ForegroundColor DarkGray
    return
}

function Test-DockerUp {
    docker info *> $null
    return ($LASTEXITCODE -eq 0)
}

if (-not (Test-DockerUp)) {
    if ($Action -eq 'start' -and (Test-Path -LiteralPath $DockerDesktop)) {
        Write-Host 'Starting Docker Desktop (waiting up to 2 minutes)...' -ForegroundColor Cyan
        Start-Process $DockerDesktop
        $deadline = (Get-Date).AddSeconds(120)
        while (-not (Test-DockerUp) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 4 }
    }
    if (-not (Test-DockerUp)) {
        Write-Host 'Docker engine is not running.' -ForegroundColor Yellow
        return
    }
}

$all     = @(docker ps -a --format '{{.Names}}')
$running = @(docker ps --format '{{.Names}}')
if ($Containers.Count -gt 0) {
    $all = @($all | Where-Object { $Containers -contains $_ })
    $running = @($running | Where-Object { $Containers -contains $_ })
}

switch ($Action) {
    'start' {
        $todo = @($all | Where-Object { $running -notcontains $_ })
        if ($todo.Count -gt 0) {
            docker start $todo | Out-Null
            Write-Host "Started $($todo.Count) container(s)." -ForegroundColor Green
        }
    }
    'stop' {
        if ($running.Count -gt 0) {
            docker stop $running | Out-Null
            Write-Host "Stopped $($running.Count) container(s)." -ForegroundColor Green
        }
    }
}

docker ps -a --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'

if ($Action -eq 'stop') {
    $q = Read-Host "`nAlso quit Docker Desktop to free system RAM? [y/N]"
    if ($q -match '^[Yy]') {
        Stop-Process -Name 'Docker Desktop' -Force -ErrorAction SilentlyContinue
        Write-Host 'Docker Desktop closed.' -ForegroundColor Green
    }
}
