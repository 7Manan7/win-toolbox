<#
.SYNOPSIS
    Outputs a concise system diagnostics summary including OS/hardware specs, uptime,
    GPU driver version, disk SMART health/wear, laptop battery health, recent Critical/Error
    System events, and BSOD minidumps. Optionally saves a report to WinToolbox-Reports.
.PARAMETER ExportReport
    Save the full diagnostic summary to Documents\WinToolbox-Reports\Diagnostics\.
.PARAMETER EventHours
    How many hours back to scan System event logs for Critical/Error events (default 48).
.EXAMPLE
    .\Get-SystemDiagnostics.ps1
    .\Get-SystemDiagnostics.ps1 -ExportReport -EventHours 72
#>
[CmdletBinding()]
param(
    [switch]$ExportReport,
    [int]$EventHours = 48
)

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

$reportLines = [System.Collections.Generic.List[string]]::new()

function Write-Section([string]$Title) {
    $line = "`n=== $Title ==="
    Write-Host $line -ForegroundColor Cyan
    $reportLines.Add($line)
}

function Write-Info([string]$Label, [string]$Value, [string]$Color = 'White') {
    $line = ("  {0,-22}: {1}" -f $Label, $Value)
    Write-Host $line -ForegroundColor $Color
    $reportLines.Add($line)
}

# 1. OS, Hardware & Uptime
Write-Section 'OS, Hardware & Uptime'
$os   = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
$cs   = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
$cpu  = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
$bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue

if ($os) {
    Write-Info 'OS' "$($os.Caption) (Build $($os.BuildNumber), $($os.OSArchitecture))"
    if ($os.LastBootUpTime) {
        $uptime = (Get-Date) - $os.LastBootUpTime
        $upStr = "{0}d {1}h {2}m (Booted: {3:yyyy-MM-dd HH:mm})" -f [int]$uptime.TotalDays, $uptime.Hours, $uptime.Minutes, $os.LastBootUpTime
        Write-Info 'Uptime' $upStr $(if ($uptime.TotalDays -gt 14) { 'Yellow' } else { 'Green' })
    }
}
if ($cs) {
    $ramGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    Write-Info 'System' "$($cs.Manufacturer) $($cs.Model)"
    Write-Info 'Memory (RAM)' "$ramGB GB"
}
if ($cpu) {
    Write-Info 'Processor' "$($cpu.Name.Trim()) ($($cpu.NumberOfCores)C/$($cpu.NumberOfLogicalProcessors)T)"
}
if ($bios) {
    Write-Info 'BIOS' "$($bios.SMBIOSBIOSVersion) ($($bios.ReleaseDate.ToString('yyyy-MM-dd')))"
}

# 2. GPU & Driver
Write-Section 'GPU & Display Drivers'
$gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)
if ($gpus.Count -eq 0) {
    Write-Info 'GPU' 'No display adapters reported' 'DarkGray'
} else {
    foreach ($g in $gpus) {
        $drvDate = if ($g.DriverDate) { $g.DriverDate.ToString('yyyy-MM-dd') } else { 'Unknown' }
        $res = if ($g.CurrentHorizontalResolution) { "$($g.CurrentHorizontalResolution)x$($g.CurrentVerticalResolution)" } else { 'N/A' }
        Write-Info 'Adapter' "$($g.Name) [$res]"
        Write-Info 'Driver' "$($g.DriverVersion) (Date: $drvDate)" 'DarkGray'
    }
}

# 3. Storage & SMART Health
Write-Section 'Disk SMART Health & Wear'
try {
    $disks = @(Get-PhysicalDisk -ErrorAction Stop)
    if ($disks.Count -eq 0) {
        Write-Info 'Storage' 'No physical disks found' 'DarkGray'
    } else {
        $diskRows = foreach ($d in $disks) {
            $rel = $null
            try { $rel = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue } catch { }
            $sizeStr = if (Get-Command Format-Size -ErrorAction SilentlyContinue) { Format-Size $d.Size } else { "$([math]::Round($d.Size / 1GB, 0)) GB" }
            [pscustomobject]@{
                Name        = $d.FriendlyName
                Media       = $d.MediaType
                Size        = $sizeStr
                Health      = $d.HealthStatus
                TempC       = if ($rel -and $null -ne $rel.Temperature) { "$($rel.Temperature) C" } else { 'N/A' }
                WearPct     = if ($rel -and $null -ne $rel.Wear) { "$($rel.Wear)%" } else { 'N/A' }
                ReadErr     = if ($rel -and $null -ne $rel.ReadErrorsTotal) { $rel.ReadErrorsTotal } else { 'N/A' }
                WriteErr    = if ($rel -and $null -ne $rel.WriteErrorsTotal) { $rel.WriteErrorsTotal } else { 'N/A' }
            }
        }
        $tableStr = ($diskRows | Format-Table -AutoSize | Out-String).TrimEnd()
        Write-Host $tableStr
        $reportLines.Add($tableStr)
    }
}
catch {
    Write-Info 'Storage' "Could not query Get-PhysicalDisk ($($_.Exception.Message))" 'Yellow'
}

# 4. Battery Health
$batteries = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
if ($batteries.Count -gt 0) {
    Write-Section 'Battery Health'
    $staticData = @(Get-CimInstance -Namespace root/wmi -ClassName BatteryStaticData -ErrorAction SilentlyContinue)
    $fullCharge = @(Get-CimInstance -Namespace root/wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue)

    for ($i = 0; $i -lt $batteries.Count; $i++) {
        $b = $batteries[$i]
        Write-Info "Battery #$($i+1)" "$($b.Name) - Charge: $($b.EstimatedChargeRemaining)%"
        if ($i -lt $staticData.Count -and $i -lt $fullCharge.Count -and $staticData[$i].DesignedCapacity -gt 0) {
            $design = $staticData[$i].DesignedCapacity
            $full   = $fullCharge[$i].FullChargedCapacity
            $health = [math]::Round(($full / $design) * 100, 1)
            $hColor = if ($health -ge 80) { 'Green' } elseif ($health -ge 60) { 'Yellow' } else { 'Red' }
            Write-Info 'Capacity Health' "$health% ($full mWh / $design mWh design)" $hColor
        }
    }
}

# 5. Recent Critical / Error System Events
Write-Section "Recent System Critical/Error Events (Last ${EventHours}h)"
try {
    $since = (Get-Date).AddHours(-$EventHours)
    $events = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2; StartTime = $since } -MaxEvents 15 -ErrorAction SilentlyContinue)
    if ($events.Count -eq 0) {
        Write-Info 'Events' "No Critical or Error events in the past $EventHours hours." 'Green'
    } else {
        $evtRows = $events | ForEach-Object {
            $msg = ($_.Message -replace '\s+', ' ').Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 77) + '...' }
            [pscustomobject]@{
                Time     = $_.TimeCreated.ToString('MM-dd HH:mm')
                Level    = $_.LevelDisplayName
                Provider = $_.ProviderName
                ID       = $_.Id
                Message  = $msg
            }
        }
        $evtTable = ($evtRows | Format-Table -AutoSize | Out-String).TrimEnd()
        Write-Host $evtTable
        $reportLines.Add($evtTable)
    }
}
catch {
    Write-Info 'Events' "Could not query System event log: $($_.Exception.Message)" 'Yellow'
}

# 6. BSOD Minidumps
Write-Section 'BSOD Crash Minidumps'
$dumpDir = Join-Path $env:SystemRoot 'Minidump'
$dumps = @()
if (Test-Path -LiteralPath $dumpDir) {
    $dumps = @(Get-ChildItem -LiteralPath $dumpDir -Filter '*.dmp' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
}
$memDump = Join-Path $env:SystemRoot 'MEMORY.DMP'
$hasMemDump = Test-Path -LiteralPath $memDump

if ($dumps.Count -eq 0 -and -not $hasMemDump) {
    Write-Info 'Crash Dumps' 'None found (clean).' 'Green'
} else {
    if ($dumps.Count -gt 0) {
        Write-Info 'Minidumps' "$($dumps.Count) file(s) found in $dumpDir" 'Yellow'
        foreach ($d in ($dumps | Select-Object -First 5)) {
            $sz = if (Get-Command Format-Size -ErrorAction SilentlyContinue) { Format-Size $d.Length } else { "$($d.Length) B" }
            Write-Info '  Dump' "$($d.Name) ($($d.LastWriteTime.ToString('yyyy-MM-dd HH:mm')), $sz)" 'DarkGray'
        }
    }
    if ($hasMemDump) {
        $md = Get-Item -LiteralPath $memDump -ErrorAction SilentlyContinue
        $sz = if (Get-Command Format-Size -ErrorAction SilentlyContinue) { Format-Size $md.Length } else { "$($md.Length) B" }
        Write-Info 'Kernel Dump' "$memDump ($($md.LastWriteTime.ToString('yyyy-MM-dd HH:mm')), $sz)" 'Yellow'
    }
}

# 7. Optional Report Export
if ($ExportReport) {
    $reportDir = if (Get-Command Get-ToolboxReportDir -ErrorAction SilentlyContinue) {
        Get-ToolboxReportDir 'Diagnostics'
    } else {
        Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WinToolbox-Reports\Diagnostics'
    }
    if (-not (Test-Path -LiteralPath $reportDir)) { New-Item -Path $reportDir -ItemType Directory -Force | Out-Null }
    $outFile = Join-Path $reportDir ('SystemDiagnostics_{0:yyyyMMdd_HHmmss}.txt' -f (Get-Date))
    $reportLines | Set-Content -LiteralPath $outFile -Encoding UTF8
    Write-Host "`nDiagnostic report saved to: $outFile" -ForegroundColor Green
}
