#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Lists startup programs (Run registry keys + Startup folders) and lets you enable/disable them.
    Also audits non-Microsoft active Scheduled Tasks in a read-only informational section.
    Uses the same mechanism as Task Manager > Startup, so it is fully reversible.
#>
[CmdletBinding()]
param()

$ra = 'Software\Microsoft\Windows\CurrentVersion'

function Get-StartupItems {
    $items = @()
    $runKeys = @(
        @{ Path = "HKCU:\$ra\Run"; Approved = "HKCU:\$ra\Explorer\StartupApproved\Run"; Scope = 'User' },
        @{ Path = "HKLM:\$ra\Run"; Approved = "HKLM:\$ra\Explorer\StartupApproved\Run"; Scope = 'Machine' },
        @{ Path = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = "HKLM:\$ra\Explorer\StartupApproved\Run32"; Scope = 'Machine (32-bit)' }
    )
    foreach ($k in $runKeys) {
        if (-not (Test-Path -LiteralPath $k.Path)) { continue }
        $props = Get-ItemProperty -LiteralPath $k.Path
        foreach ($p in ($props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' })) {
            $items += [pscustomobject]@{
                Name     = $p.Name
                Command  = [string]$p.Value
                Scope    = $k.Scope
                Approved = $k.Approved
            }
        }
    }
    $folders = @(
        @{ Path = [Environment]::GetFolderPath('Startup');       Approved = "HKCU:\$ra\Explorer\StartupApproved\StartupFolder"; Scope = 'User folder' },
        @{ Path = [Environment]::GetFolderPath('CommonStartup'); Approved = "HKLM:\$ra\Explorer\StartupApproved\StartupFolder"; Scope = 'All-users folder' }
    )
    foreach ($f in $folders) {
        if (-not (Test-Path -LiteralPath $f.Path)) { continue }
        Get-ChildItem -LiteralPath $f.Path -File -Force | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
            $items += [pscustomobject]@{
                Name     = $_.Name
                Command  = $_.FullName
                Scope    = $f.Scope
                Approved = $f.Approved
            }
        }
    }
    return $items
}

function Get-ItemStatus($item) {
    $v = $null
    if (Test-Path -LiteralPath $item.Approved) {
        $v = (Get-ItemProperty -LiteralPath $item.Approved -Name $item.Name -ErrorAction SilentlyContinue).($item.Name)
    }
    if ($v -is [byte[]] -and $v.Length -gt 0 -and ($v[0] -band 1)) { 'Disabled' } else { 'Enabled' }
}

function Set-ItemStatus($item, [bool]$enable) {
    if (-not (Test-Path -LiteralPath $item.Approved)) {
        New-Item -Path $item.Approved -Force | Out-Null
    }
    $first = if ($enable) { 2 } else { 3 }
    $bytes = [byte[]]($first, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    Set-ItemProperty -LiteralPath $item.Approved -Name $item.Name -Value $bytes -Type Binary
}

function Get-NonMicrosoftScheduledTasks {
    try {
        Get-ScheduledTask -ErrorAction SilentlyContinue |
            Where-Object {
                $_.TaskPath -notmatch '(?i)^\\Microsoft\\' -and
                $_.TaskPath -notmatch '(?i)^\\Windows\\'
            } |
            Sort-Object TaskName
    }
    catch {
        @()
    }
}

$showTasks = $true

while ($true) {
    Clear-Host
    Write-Host '======================================================' -ForegroundColor Cyan
    Write-Host '               Windows Startup Manager                ' -ForegroundColor Cyan
    Write-Host '======================================================' -ForegroundColor Cyan
    
    $items = @(Get-StartupItems)
    Write-Host "--- Startup Applications & Registry Entries ($($items.Count)) ---`n" -ForegroundColor Yellow

    for ($i = 0; $i -lt $items.Count; $i++) {
        $st = Get-ItemStatus $items[$i]
        $color = if ($st -eq 'Enabled') { 'Green' } else { 'DarkGray' }
        $cmd = $items[$i].Command
        if ($cmd.Length -gt 55) { $cmd = $cmd.Substring(0, 52) + '...' }
        Write-Host ('[{0,2}] {1,-9} {2,-26} {3,-16} {4}' -f ($i + 1), $st, $items[$i].Name, $items[$i].Scope, $cmd) -ForegroundColor $color
    }
    if ($items.Count -eq 0) {
        Write-Host 'No standard startup items found.' -ForegroundColor DarkGray
    }

    if ($showTasks) {
        $tasks = @(Get-NonMicrosoftScheduledTasks)
        Write-Host "`n--- Non-Microsoft Scheduled Tasks ($($tasks.Count) - Read-Only) ---" -ForegroundColor Yellow
        if ($tasks.Count -gt 0) {
            foreach ($t in $tasks) {
                $tState = $t.State
                $tColor = if ($tState -eq 'Ready' -or $tState -eq 'Running') { 'Green' } else { 'DarkGray' }
                $actionStr = ($t.Actions | Where-Object { $_.Execute } | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join '; '
                if ($actionStr.Length -gt 60) { $actionStr = $actionStr.Substring(0, 57) + '...' }
                Write-Host (' • {0,-10} {1,-30} {2}' -f $tState, $t.TaskName, $actionStr) -ForegroundColor $tColor
            }
        } else {
            Write-Host '  No third-party scheduled tasks found.' -ForegroundColor DarkGray
        }
    }

    Write-Host "`n------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "[Number(s)] Toggle item (e.g. 1,3)  [T] Toggle Task View  [R] Refresh  [Q] Quit" -ForegroundColor DarkGray
    $in = (Read-Host "Select option").Trim()

    if ($in -match '^[Qq]$') { break }
    if ($in -match '^[Rr]$') { continue }
    if ($in -match '^[Tt]$') { $showTasks = -not $showTasks; continue }

    foreach ($tok in ($in -split '[,\s]+' | Where-Object { $_ -match '^\d+$' })) {
        $n = [int]$tok
        if ($n -ge 1 -and $n -le $items.Count) {
            $it = $items[$n - 1]
            $enable = (Get-ItemStatus $it) -eq 'Disabled'
            Set-ItemStatus $it $enable
            Write-Host "Set '$($it.Name)' to $(if ($enable) { 'Enabled' } else { 'Disabled' })." -ForegroundColor Cyan
        }
    }
    Start-Sleep -Milliseconds 600
}
Write-Host 'Done. Startup app changes apply at next sign-in.' -ForegroundColor Green
