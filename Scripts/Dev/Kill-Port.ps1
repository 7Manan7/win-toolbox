<#
.SYNOPSIS
    Finds which processes are listening on or holding one or more TCP ports (e.g. stuck Spring Boot / Node servers)
    and offers to terminate them (including child processes).
.EXAMPLE
    .\Kill-Port.ps1 -Ports 8080,3306
.NOTES
    Does not require Administrator rights to inspect ports. If terminating a system or elevated service,
    displays a clear hint to elevate with Administrator privileges.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$Ports
)

if (-not $Ports) {
    $Ports = Read-Host 'Port(s) to free (comma-separated, e.g. 8080,3306)'
}

$list = @($Ports -split '[,\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
if ($list.Count -eq 0) {
    Write-Host 'No valid port numbers provided.' -ForegroundColor Red
    return
}

$isAdmin = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent().IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

foreach ($port in $list) {
    Write-Host "`n--- Port $port ---" -ForegroundColor Cyan
    $conns = @(Get-NetTCPConnection -LocalPort $port -ErrorAction SilentlyContinue |
        Where-Object { $_.State -ne 'TimeWait' -and $_.OwningProcess -ne 0 })

    if ($conns.Count -eq 0) {
        Write-Host 'Port is free - no active process is listening.' -ForegroundColor Green
        continue
    }

    foreach ($procId in ($conns.OwningProcess | Sort-Object -Unique)) {
        $states = ($conns | Where-Object OwningProcess -eq $procId | Select-Object -ExpandProperty State -Unique) -join ', '
        if ($procId -eq 4) {
            Write-Host "Held by Windows System kernel (PID 4) [$states] - usually HTTP.sys / IIS; cannot be terminated directly." -ForegroundColor Yellow
            continue
        }

        $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
        $pname = if ($p) { $p.ProcessName } else { '(unknown process)' }
        Write-Host ("PID {0}  {1}  [{2}]" -f $procId, $pname, $states)
        if ($p -and $p.Path) { Write-Host "     Path: $($p.Path)" -ForegroundColor DarkGray }

        $a = Read-Host "Kill $pname (PID $procId) and child processes? [y/N]"
        if ($a -match '^[Yy]') {
            if ($PSCmdlet.ShouldProcess("PID $procId ($pname)", "Terminate process tree")) {
                $output = taskkill.exe /PID $procId /T /F 2>&1
                if ($LASTEXITCODE -eq 0) {
                    Write-Host "Terminated process $pname (PID $procId)." -ForegroundColor Green
                } else {
                    Write-Host "Failed to terminate PID $procId : $output" -ForegroundColor Red
                    if (-not $isAdmin) {
                        Write-Host "Hint: This process may require Administrator privileges. Re-run Kill-Port.ps1 as Administrator." -ForegroundColor Yellow
                    }
                }
            }
        }
    }
}
