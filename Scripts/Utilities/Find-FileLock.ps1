<#
.SYNOPSIS
    Finds processes locking a file or folder using the Windows Restart Manager API (rstrtmgr.dll)
    and optionally terminates them.
.PARAMETER Path
    Path to the locked file or folder.
.PARAMETER Kill
    Automatically terminate locking processes (after confirmation / ShouldProcess).
.EXAMPLE
    .\Find-FileLock.ps1 -Path "C:\Temp\locked.log"
    .\Find-FileLock.ps1 -Path "C:\Projects\MyApp\bin" -Kill
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Position = 0)]
    [string]$Path,

    [switch]$Kill
)

if (-not $Path) {
    $Path = (Read-Host 'File or folder path to check').Trim().Trim('"')
}

if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
    Write-Host "Path not found: $Path" -ForegroundColor Red
    return
}

$resolvedPath = (Resolve-Path -LiteralPath $Path).Path

$rmSource = @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class WinToolboxRestartManager
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RM_UNIQUE_PROCESS
    {
        public int dwProcessId;
        public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime;
    }

    public enum RM_APP_TYPE
    {
        RmUnknownApp = 0,
        RmMainWindow = 1,
        RmOtherWindow = 2,
        RmService = 3,
        RmExplorer = 4,
        RmConsole = 5,
        RmCritical = 1000
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct RM_PROCESS_INFO
    {
        public RM_UNIQUE_PROCESS Process;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
        public string strAppName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
        public string strServiceShortName;
        public RM_APP_TYPE ApplicationType;
        public uint AppStatus;
        public uint TSSessionId;
        [MarshalAs(UnmanagedType.Bool)]
        public bool bRestartable;
    }

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmStartSession(out uint pSessionHandle, int dwSessionFlags, StringBuilder strSessionKey);

    [DllImport("rstrtmgr.dll")]
    private static extern int RmEndSession(uint pSessionHandle);

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmRegisterResources(
        uint pSessionHandle,
        uint nFiles, string[] rgsFileNames,
        uint nApplications, RM_UNIQUE_PROCESS[] rgApplications,
        uint nServices, string[] rgsServiceNames);

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmGetList(
        uint pSessionHandle,
        out uint pnProcInfoNeeded,
        ref uint pnProcInfo,
        [In, Out] RM_PROCESS_INFO[] rgAffectedApps,
        out uint lpdwRebootReasons);

    private const int ERROR_MORE_DATA = 234;

    public static RM_PROCESS_INFO[] GetLockingProcesses(string[] filePaths)
    {
        uint handle;
        StringBuilder key = new StringBuilder(Guid.NewGuid().ToString("N"));
        int res = RmStartSession(out handle, 0, key);
        if (res != 0)
        {
            throw new System.ComponentModel.Win32Exception(res, "RmStartSession failed with error code " + res);
        }

        try
        {
            res = RmRegisterResources(handle, (uint)filePaths.Length, filePaths, 0, null, 0, null);
            if (res != 0)
            {
                throw new System.ComponentModel.Win32Exception(res, "RmRegisterResources failed with error code " + res);
            }

            uint pnProcInfoNeeded = 0;
            uint pnProcInfo = 0;
            uint lpdwRebootReasons = 0;

            res = RmGetList(handle, out pnProcInfoNeeded, ref pnProcInfo, null, out lpdwRebootReasons);
            if (res == ERROR_MORE_DATA)
            {
                RM_PROCESS_INFO[] processInfo = new RM_PROCESS_INFO[pnProcInfoNeeded];
                pnProcInfo = pnProcInfoNeeded;
                res = RmGetList(handle, out pnProcInfoNeeded, ref pnProcInfo, processInfo, out lpdwRebootReasons);
                if (res == 0)
                {
                    RM_PROCESS_INFO[] result = new RM_PROCESS_INFO[pnProcInfo];
                    Array.Copy(processInfo, result, pnProcInfo);
                    return result;
                }
                throw new System.ComponentModel.Win32Exception(res, "RmGetList failed with error code " + res);
            }
            else if (res != 0)
            {
                throw new System.ComponentModel.Win32Exception(res, "RmGetList failed with error code " + res);
            }

            return new RM_PROCESS_INFO[0];
        }
        finally
        {
            RmEndSession(handle);
        }
    }
}
'@

if (-not ('WinToolboxRestartManager' -as [type])) {
    Add-Type -TypeDefinition $rmSource -Language CSharp
}

$targetFiles = @()
if (Test-Path -LiteralPath $resolvedPath -PathType Container) {
    Write-Host "Enumerating files under folder: $resolvedPath" -ForegroundColor Cyan
    $targetFiles = @(Get-ChildItem -LiteralPath $resolvedPath -File -Recurse -Force -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
    if ($targetFiles.Count -eq 0) {
        Write-Host "No files found inside '$resolvedPath' to check for locks." -ForegroundColor Yellow
        return
    }
} else {
    $targetFiles = @($resolvedPath)
}

Write-Host "Checking $($targetFiles.Count) file(s) via Windows Restart Manager..." -ForegroundColor Cyan

try {
    $locking = [WinToolboxRestartManager]::GetLockingProcesses($targetFiles)
}
catch {
    Write-Host "Error querying Restart Manager: $($_.Exception.Message)" -ForegroundColor Red
    return
}

if (-not $locking -or $locking.Count -eq 0) {
    Write-Host "No locking processes detected for '$resolvedPath'." -ForegroundColor Green
    return
}

$results = foreach ($info in $locking) {
    $procId = $info.Process.dwProcessId
    $procObj = Get-Process -Id $procId -ErrorAction SilentlyContinue
    $exePath = if ($procObj -and $procObj.Path) { $procObj.Path } else { '' }
    [pscustomobject]@{
        PID         = $procId
        ProcessName = if ($procObj) { $procObj.ProcessName } else { $info.strAppName }
        AppName     = $info.strAppName
        AppType     = $info.ApplicationType
        Service     = $info.strServiceShortName
        Path        = $exePath
    }
}

$uniqueResults = @($results | Sort-Object PID -Unique)
Write-Host "`nFound $($uniqueResults.Count) locking process(es):" -ForegroundColor Yellow
$uniqueResults | Format-Table PID, ProcessName, AppType, Service, AppName -AutoSize

$doKill = $Kill
if (-not $doKill) {
    $ans = (Read-Host "`nTerminate locking process(es)? [y/N]").Trim()
    $doKill = [bool]($ans -match '^[Yy]')
}

if ($doKill) {
    foreach ($p in $uniqueResults) {
        if ($p.PID -eq $PID) {
            Write-Warning "Skipping current PowerShell process (PID $($p.PID))."
            continue
        }
        if ($PSCmdlet.ShouldProcess("$($p.ProcessName) (PID $($p.PID))", "Terminate locking process")) {
            try {
                Stop-Process -Id $p.PID -Force -ErrorAction Stop
                Write-Host "[+] Terminated $($p.ProcessName) (PID $($p.PID))." -ForegroundColor Green
            }
            catch {
                Write-Host "[-] Could not terminate PID $($p.PID): $($_.Exception.Message)" -ForegroundColor Red
            }
        }
    }
}
