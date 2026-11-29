#Requires -RunAsAdministrator
<#
.SYNOPSIS
    ON : Switches to the High Performance power plan (if supported), enables Windows Game Mode,
         pauses chosen background telemetry/indexing services that are currently running,
         and closes chosen background applications.
    OFF: Restores previous power plan and restarts only the services that were previously running.
.EXAMPLE
    .\Game-Mode.ps1 -Mode On
.NOTES
    Loads customizations from config.local.json if present.
#>
[CmdletBinding()]
param(
    [ValidateSet('On', 'Off')]
    [string]$Mode
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

# ------------ config & defaults ------------
$cfg = if (Get-Command Get-ToolboxConfig -ErrorAction SilentlyContinue) { Get-ToolboxConfig 'GameMode' } else { $null }

$ServicesToPause = if ($cfg -and $cfg.ServicesToPause -and $cfg.ServicesToPause.Count -gt 0) {
    @($cfg.ServicesToPause)
} else {
    @('wuauserv', 'SysMain', 'WSearch', 'DiagTrack')
}

$ProcessesToClose = if ($cfg -and $cfg.ProcessesToClose -and $cfg.ProcessesToClose.Count -gt 0) {
    @($cfg.ProcessesToClose)
} else {
    @('OneDrive', 'Teams', 'ms-teams', 'Skype', 'Dropbox', 'GoogleDriveFS')
}

$HighPerfGuid = if ($cfg -and $cfg.PowerPlanGuid) { $cfg.PowerPlanGuid } else { '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' }
$BalancedGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'
# --------------------------------------------

$StateDir  = Join-Path $env:ProgramData 'WinToolbox\GameMode'
$StateFile = Join-Path $StateDir 'state.json'

if (-not $Mode) {
    $m = (Read-Host 'Game mode [on/off]').Trim().ToLower()
    $Mode = switch ($m) { 'on' { 'On' } 'off' { 'Off' } default { $null } }
    if (-not $Mode) { Write-Host 'Invalid choice.' -ForegroundColor Red; return }
}

function Get-ActiveSchemeGuid {
    try {
        $line = powercfg /getactivescheme 2>$null
        if ($line -match '([0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})') { return $Matches[1] }
    }
    catch { }
    return $null
}

if ($Mode -eq 'On') {
    if (Test-Path -LiteralPath $StateFile) {
        Write-Host 'Game mode is already active (saved state exists). Run with -Mode Off first to restore settings.' -ForegroundColor Yellow
        return
    }
    $prevScheme = Get-ActiveSchemeGuid

    # Power plan optimization (with Windows 11 Modern Standby handling)
    $allPlans = & powercfg /list 2>$null
    $targetScheme = $null

    if ($allPlans -match $HighPerfGuid) {
        $targetScheme = $HighPerfGuid
    } else {
        # Check if system uses Modern Standby (S0)
        $availStates = & powercfg /a 2>$null
        $isModernStandby = ($availStates -match 'Standby\s*\(S0 Low Power Idle\)')
        
        if ($isModernStandby) {
            Write-Host '[i] System uses Modern Standby (S0 Low Power Idle); power scheme is managed automatically.' -ForegroundColor DarkGray
        } else {
            try {
                $dup = & powercfg -duplicatescheme $HighPerfGuid 2>$null
                if ($dup -match '([0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})') {
                    $targetScheme = $Matches[1]
                }
            }
            catch { }
        }
    }

    if ($targetScheme) {
        & powercfg /setactive $targetScheme 2>$null
        Write-Host '[+] Power plan: High performance active'
    }

    $onBattery = (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1).BatteryStatus -eq 1
    if ($onBattery) {
        Write-Host '[!] Running on battery: plug into AC power for maximum gaming performance.' -ForegroundColor Yellow
    }

    # Windows Game Mode
    try {
        $gb = 'HKCU:\Software\Microsoft\GameBar'
        if (-not (Test-Path -LiteralPath $gb)) { New-Item -Path $gb -Force | Out-Null }
        Set-ItemProperty -LiteralPath $gb -Name AutoGameModeEnabled -Value 1 -Type DWord
        Write-Host '[+] Windows Game Mode enabled'
    }
    catch {
        Write-Host "[!] Could not update GameBar registry: $($_.Exception.Message)" -ForegroundColor DarkGray
    }

    # Pause services that were actually running
    $pausedServices = @()
    foreach ($s in $ServicesToPause) {
        $svc = Get-Service -Name $s -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') {
            try {
                Stop-Service -Name $s -Force -ErrorAction Stop
                $pausedServices += $s
                Write-Host "[+] Paused background service: $s"
            }
            catch {
                Write-Host "[!] Could not pause service $s" -ForegroundColor DarkGray
            }
        }
    }

    # Close non-essential background applications
    foreach ($p in $ProcessesToClose) {
        $procs = Get-Process -Name $p -ErrorAction SilentlyContinue
        if ($procs) {
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            Write-Host "[+] Closed background application: $p"
        }
    }

    # Save state
    if (-not (Test-Path -LiteralPath $StateDir)) {
        New-Item -Path $StateDir -ItemType Directory -Force | Out-Null
    }
    $stateData = @{
        scheme   = $prevScheme
        services = $pausedServices
        timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    }
    $stateData | ConvertTo-Json | Set-Content -LiteralPath $StateFile -Encoding UTF8

    Write-Host "`nGame Mode: ON. Run 'Game-Mode.ps1 -Mode Off' when finished." -ForegroundColor Green
}
else {
    # Mode Off: Restore exact prior state
    $schemeToRestore = $BalancedGuid
    $servicesToRestart = @()

    if (Test-Path -LiteralPath $StateFile) {
        try {
            $state = Get-Content -LiteralPath $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($state.scheme) { $schemeToRestore = $state.scheme }
            if ($state.services) { $servicesToRestart = @($state.services) }
        }
        catch { }
    } else {
        Write-Host "No active Game Mode state file found. Restoring standard defaults..." -ForegroundColor DarkGray
    }

    if ($schemeToRestore) {
        & powercfg /setactive $schemeToRestore 2>$null
        Write-Host '[+] Power plan restored'
    }

    # Restart ONLY the services that were previously recorded as running
    foreach ($s in $servicesToRestart) {
        if ($s) {
            try {
                Start-Service -Name $s -ErrorAction SilentlyContinue
                Write-Host "[+] Restarted service: $s"
            }
            catch {
                Write-Host "[!] Could not restart service ${s}: $($_.Exception.Message)" -ForegroundColor DarkGray
            }
        }
    }

    if (Test-Path -LiteralPath $StateFile) {
        Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
    }

    Write-Host "`nGame Mode: OFF. System returned to standard profile." -ForegroundColor Green
}
