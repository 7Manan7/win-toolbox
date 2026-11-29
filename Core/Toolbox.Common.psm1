<#
.SYNOPSIS
    Shared utility functions and common configuration loader for Windows Toolbox.
.DESCRIPTION
    Provides reusable cross-version (Windows PowerShell 5.1 & PowerShell 7+) utilities
    for size formatting, privilege checks, self-elevation, reports directory management,
    configuration loading, and safe directory cleaning.
#>

function Format-Size {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [double]$Bytes
    )

    if ($Bytes -ge 1GB) {
        return ('{0:N2} GB' -f ($Bytes / 1GB))
    }
    elseif ($Bytes -ge 1MB) {
        return ('{0:N1} MB' -f ($Bytes / 1MB))
    }
    elseif ($Bytes -ge 1KB) {
        return ('{0:N0} KB' -f ($Bytes / 1KB))
    }
    else {
        return ('{0:N0} B' -f [math]::Max(0, $Bytes))
    }
}

function Get-DirSize {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) { return 0 }

    try {
        $measure = Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue |
                   Measure-Object -Property Length -Sum
        if ($measure -and $null -ne $measure.Sum) {
            return [double]$measure.Sum
        }
    }
    catch { }
    return 0
}

function Test-IsAdmin {
    [CmdletBinding()]
    param()

    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = [Security.Principal.WindowsPrincipal]$identity
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch {
        return $false
    }
}

function Invoke-SelfElevate {
    [CmdletBinding()]
    param(
        [string[]]$ArgumentList = @(),
        [string]$WorkingDirectory = $null
    )

    if (Test-IsAdmin) { return $true }

    $callerScript = $MyInvocation.PSCommandPath
    if (-not $callerScript) {
        $callerScript = (Get-Variable -Name PSCommandPath -Scope 1 -ErrorAction SilentlyContinue).Value
    }
    if (-not $callerScript) {
        Write-Warning "Cannot determine script path for self-elevation."
        return $false
    }

    if (-not $WorkingDirectory) {
        $WorkingDirectory = Split-Path -Parent $callerScript
    }

    # Determine powershell binary (prefer pwsh if currently in pwsh, otherwise powershell.exe)
    $psExe = if ($PSVersionTable.PSEdition -eq 'Core') {
        $pwshCmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue
        if ($pwshCmd) { $pwshCmd.Source } else { 'powershell.exe' }
    } else {
        'powershell.exe'
    }

    $elevatedArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$callerScript`"") + $ArgumentList

    try {
        Start-Process $psExe -Verb RunAs -WorkingDirectory "$WorkingDirectory" -ArgumentList $elevatedArgs
        exit 0
    }
    catch {
        Write-Warning "Elevation request was cancelled or denied: $($_.Exception.Message)"
        return $false
    }
}

function Get-ToolboxReportDir {
    [CmdletBinding()]
    param(
        [string]$SubFolder = ''
    )

    $docs = [Environment]::GetFolderPath('MyDocuments')
    if (-not $docs) {
        $docs = Join-Path $HOME 'Documents'
    }

    $baseDir = Join-Path $docs 'WinToolbox-Reports'
    $targetDir = if ($SubFolder) { Join-Path $baseDir $SubFolder } else { $baseDir }

    if (-not (Test-Path -LiteralPath $targetDir)) {
        New-Item -ItemType Directory -LiteralPath $targetDir -Force | Out-Null
    }

    return $targetDir
}

function Get-ToolboxConfig {
    [CmdletBinding()]
    param(
        [string]$Section = ''
    )

    # Locate RepoRoot as parent of Core directory
    $repoRoot = Split-Path -Parent $PSScriptRoot
    if (-not $repoRoot -or -not (Test-Path $repoRoot)) {
        $repoRoot = (Get-Location).Path
    }

    $exampleFile = Join-Path $repoRoot 'config.example.json'
    $localFile   = Join-Path $repoRoot 'config.local.json'

    $config = @{}

    # Load defaults from config.example.json if present
    if (Test-Path -LiteralPath $exampleFile) {
        try {
            $raw = Get-Content -LiteralPath $exampleFile -Raw -Encoding UTF8 -ErrorAction Stop
            $jsonObj = ConvertFrom-Json $raw
            if ($jsonObj) {
                foreach ($prop in $jsonObj.PSObject.Properties) {
                    $config[$prop.Name] = $prop.Value
                }
            }
        }
        catch {
            Write-Verbose "Could not parse $exampleFile: $($_.Exception.Message)"
        }
    }

    # Merge user overrides from config.local.json if present
    if (Test-Path -LiteralPath $localFile) {
        try {
            $rawLocal = Get-Content -LiteralPath $localFile -Raw -Encoding UTF8 -ErrorAction Stop
            $jsonLocal = ConvertFrom-Json $rawLocal
            if ($jsonLocal) {
                foreach ($prop in $jsonLocal.PSObject.Properties) {
                    if ($config.ContainsKey($prop.Name) -and ($config[$prop.Name] -is [PSCustomObject]) -and ($prop.Value -is [PSCustomObject])) {
                        # Merge sub-properties
                        foreach ($subProp in $prop.Value.PSObject.Properties) {
                            $config[$prop.Name].($subProp.Name) = $subProp.Value
                        }
                    } else {
                        $config[$prop.Name] = $prop.Value
                    }
                }
            }
        }
        catch {
            Write-Warning "Could not parse $localFile: $($_.Exception.Message)"
        }
    }

    if ($Section) {
        if ($config.ContainsKey($Section)) {
            return $config[$Section]
        }
        return $null
    }

    return $config
}

function Clear-DirectoryContents {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $false)]
        [string]$Label = '',

        [switch]$WhatIf
    )

    if (-not $Label) { $Label = $Path }

    if (-not (Test-Path -LiteralPath $Path)) {
        return [PSCustomObject]@{
            Path           = $Path
            Label          = $Label
            FreedBytes     = 0
            EstimatedBytes = 0
            Cleared        = $false
        }
    }

    $estimatedBytes = Get-DirSize -Path $Path

    # Handle -WhatIf preview mode
    if ($WhatIf -or $WhatIfPreference) {
        Write-Host ('  [WhatIf] {0,-40} ~{1,10}' -f $Label, (Format-Size $estimatedBytes)) -ForegroundColor DarkGray
        return [PSCustomObject]@{
            Path           = $Path
            Label          = $Label
            FreedBytes     = 0
            EstimatedBytes = $estimatedBytes
            Cleared        = $false
        }
    }

    if ($PSCmdlet.ShouldProcess($Path, "Clear directory contents ($Label)")) {
        $beforeSize = Get-DirSize -Path $Path

        try {
            # Delete child files and subdirectories
            Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue |
                ForEach-Object {
                    Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                }
        }
        catch { }

        $afterSize = Get-DirSize -Path $Path
        $freedBytes = [math]::Max(0, ($beforeSize - $afterSize))

        Write-Host ('  {0,-40} {1,10}' -f $Label, (Format-Size $freedBytes))

        return [PSCustomObject]@{
            Path           = $Path
            Label          = $Label
            FreedBytes     = $freedBytes
            EstimatedBytes = $beforeSize
            Cleared        = $true
        }
    }

    return [PSCustomObject]@{
        Path           = $Path
        Label          = $Label
        FreedBytes     = 0
        EstimatedBytes = $estimatedBytes
        Cleared        = $false
    }
}

Export-ModuleMember -Function Format-Size, Get-DirSize, Test-IsAdmin, Invoke-SelfElevate, `
                              Get-ToolboxReportDir, Get-ToolboxConfig, Clear-DirectoryContents
