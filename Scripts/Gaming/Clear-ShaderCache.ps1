<#
.SYNOPSIS
    Clears GPU shader and DirectX caches (NVIDIA, AMD, Windows D3D). Useful after a driver update
    or when games stutter or crash. The first launch of each game afterwards rebuilds shaders
    (slightly longer loading / brief stutter), then it returns to normal.
.NOTES
    Close your games and launchers first. Supports -WhatIf to preview estimated reclaimable space.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param()

$commonModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Core\Toolbox.Common.psm1'
if (Test-Path -LiteralPath $commonModule) {
    Import-Module $commonModule -Force -ErrorAction SilentlyContinue
}

$paths = [ordered]@{
    'NVIDIA DirectX cache'     = "$env:LOCALAPPDATA\NVIDIA\DXCache"
    'NVIDIA OpenGL cache'      = "$env:LOCALAPPDATA\NVIDIA\GLCache"
    'NVIDIA compute cache'     = "$env:LOCALAPPDATA\NVIDIA\ComputeCache"
    'NVIDIA NV_Cache (user)'   = "$env:LOCALAPPDATA\NVIDIA Corporation\NV_Cache"
    'NVIDIA NV_Cache (system)' = "$env:ProgramData\NVIDIA Corporation\NV_Cache"
    'AMD DirectX cache'        = "$env:LOCALAPPDATA\AMD\DxCache"
    'AMD OpenGL cache'         = "$env:LOCALAPPDATA\AMD\GLCache"
    'Windows D3D shader cache' = "$env:LOCALAPPDATA\D3DSCache"
}

Write-Host "`nScanning GPU Shader Caches..." -ForegroundColor Cyan

$totalEstimated = 0
$totalFreed = 0
$isWhatIf = $WhatIfPreference -or $PSBoundParameters.ContainsKey('WhatIf')

foreach ($entry in $paths.GetEnumerator()) {
    if (-not (Test-Path -LiteralPath $entry.Value)) { continue }

    if (Get-Command Clear-DirectoryContents -ErrorAction SilentlyContinue) {
        $res = Clear-DirectoryContents -Path $entry.Value -Label $entry.Key -WhatIf:$isWhatIf
        $totalEstimated += $res.EstimatedBytes
        $totalFreed += $res.FreedBytes
    } else {
        $size = (Get-ChildItem -LiteralPath $entry.Value -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        if (-not $size) { $size = 0 }
        $totalEstimated += $size
        if ($isWhatIf) {
            Write-Host ('  [WhatIf] {0,-28} ~{1,10}' -f $entry.Key, (Format-Size $size)) -ForegroundColor DarkGray
        } else {
            Get-ChildItem -LiteralPath $entry.Value -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host ('  {0,-28} {1,10}' -f $entry.Key, (Format-Size $size))
            $totalFreed += $size
        }
    }
}

if ($isWhatIf) {
    Write-Host ("`n[WhatIf] Total estimated space to reclaim: {0}" -f (Format-Size $totalEstimated)) -ForegroundColor Yellow
} else {
    Write-Host ("`nTotal disk space actually freed: {0}" -f (Format-Size $totalFreed)) -ForegroundColor Green
    Write-Host 'Tip: First launch of each game will take slightly longer while shaders recompile.' -ForegroundColor DarkGray
}
