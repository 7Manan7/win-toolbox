#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Creates a System Restore point immediately using Invoke-CimMethod.
    Compatible with both Windows PowerShell 5.1 and PowerShell 7+.
    Temporarily lifts the Windows default 24-hour creation frequency limit.
#>
[CmdletBinding()]
param(
    [string]$Description
)

if (-not $Description) {
    $Description = Read-Host 'Restore point description [Manual restore point]'
    if (-not $Description) { $Description = 'Manual restore point' }
}

$sysDrive = $env:SystemDrive + '\'

# Attempt to enable system restore on system drive if needed
try {
    if (Get-Command Enable-ComputerRestore -ErrorAction SilentlyContinue) {
        Enable-ComputerRestore -Drive $sysDrive -ErrorAction SilentlyContinue
    } else {
        # PowerShell 7 fallback via CIM
        Invoke-CimMethod -Namespace root/default -ClassName SystemRestore -MethodName Enable -Arguments @{ Drive = $sysDrive } -ErrorAction SilentlyContinue | Out-Null
    }
}
catch {
    Write-Warning "Could not verify System Protection status: $($_.Exception.Message)"
}

# Temporarily lift the 24-hour frequency restriction
$key  = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
$name = 'SystemRestorePointCreationFrequency'
$oldValue = $null
if (Test-Path -LiteralPath $key) {
    $oldValue = (Get-ItemProperty -LiteralPath $key -Name $name -ErrorAction SilentlyContinue).$name
    Set-ItemProperty -LiteralPath $key -Name $name -Value 0 -Type DWord -ErrorAction SilentlyContinue
}

try {
    Write-Host "Creating System Restore point: '$Description'..." -ForegroundColor Cyan
    # RestorePointType: 12 = MODIFY_SETTINGS, EventType: 100 = BEGIN_SYSTEM_CHANGE
    $result = Invoke-CimMethod -Namespace root/default -ClassName SystemRestore `
                -MethodName CreateRestorePoint `
                -Arguments @{
                    Description      = $Description
                    RestorePointType = [uint32]12
                    EventType        = [uint32]100
                } -ErrorAction Stop

    if ($result.ReturnValue -eq 0) {
        Write-Host "Restore point created successfully." -ForegroundColor Green
    } else {
        Write-Host "CIM invocation returned code: $($result.ReturnValue)" -ForegroundColor Yellow
    }
}
catch {
    Write-Host "Failed to create restore point via CIM: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    if (Test-Path -LiteralPath $key) {
        if ($null -ne $oldValue) {
            Set-ItemProperty -LiteralPath $key -Name $name -Value $oldValue -Type DWord -ErrorAction SilentlyContinue
        } else {
            Remove-ItemProperty -LiteralPath $key -Name $name -ErrorAction SilentlyContinue
        }
    }
}

Write-Host "`n--- Recent Restore Points ---" -ForegroundColor Cyan
try {
    $points = Get-CimInstance -Namespace root/default -ClassName SystemRestore -ErrorAction Stop |
              Sort-Object SequenceNumber -Descending | Select-Object -First 5
    if ($points) {
        $points | Select-Object SequenceNumber, Description,
            @{n = 'Created'; e = {
                if ($_.CreationTime) {
                    try { [Management.ManagementDateTimeConverter]::ToDateTime($_.CreationTime) }
                    catch { $_.CreationTime }
                } else { 'N/A' }
            }} | Format-Table -AutoSize
    } else {
        Write-Host "No prior restore points listed." -ForegroundColor DarkGray
    }
}
catch {
    if (Get-Command Get-ComputerRestorePoint -ErrorAction SilentlyContinue) {
        Get-ComputerRestorePoint -ErrorAction SilentlyContinue |
            Sort-Object SequenceNumber -Descending | Select-Object -First 5 | Format-Table -AutoSize
    }
}
