<#
.SYNOPSIS
  Interactive NVIDIA Shader Heap (0x001ABC0F) + DXCache Isolation setup helper for ButterCream.
  Prevents 0x887A0005 (DXGI_ERROR_DEVICE_REMOVED) crashes caused by NVIDIA's default 512 MiB shader heap.
#>
[CmdletBinding()]
param(
    [switch]$Status,
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot

function Find-LarpExe {
    $c = Join-Path $RepoRoot 'bin\larp.exe'
    if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
    $c2 = Join-Path $RepoRoot 'bin\larp-diag.exe'
    if (Test-Path -LiteralPath $c2 -PathType Leaf) { return $c2 }
    return $null
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-NvidiaGpuInfo {
    $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
    if (-not $smi) {
        $fallback = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
        if (Test-Path -LiteralPath $fallback) { $smi = $fallback }
    }
    if ($smi) {
        try {
            $exe = if ($smi -is [string]) { $smi } else { $smi.Source }
            $raw = & $exe --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null
            if ($LASTEXITCODE -eq 0 -and $raw) {
                $first = ($raw | Select-Object -First 1).ToString().Trim()
                $parts = $first -split ','
                if ($parts.Count -ge 2) {
                    $name = $parts[0].Trim()
                    $mib  = [double]($parts[1].Trim())
                    return [PSCustomObject]@{
                        Name   = $name
                        VramGb = [math]::Round($mib / 1024.0, 1)
                        VramMb = [int]$mib
                        Source = 'nvidia-smi'
                    }
                }
            }
        } catch { }
    }

    try {
        $regPath = 'HKLM:\SYSTEM\ControlSet001\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*'
        $items = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue |
            Where-Object { $_.DriverDesc -match 'NVIDIA' -and $_.'HardwareInformation.qwMemorySize' }
        $gpu = $items | Select-Object -First 1
        if ($gpu) {
            $bytes = [double]$gpu.'HardwareInformation.qwMemorySize'
            return [PSCustomObject]@{
                Name   = $gpu.DriverDesc
                VramGb = [math]::Round($bytes / 1GB, 1)
                VramMb = [int]($bytes / 1MB)
                Source = 'registry'
            }
        }
    } catch { }

    return $null
}

Write-Host '=====================================================================' -ForegroundColor Cyan
Write-Host '  ButterCream - NVIDIA Shader Heap (0x001ABC0F) & DXCache Isolation' -ForegroundColor Cyan
Write-Host '=====================================================================' -ForegroundColor Cyan
Write-Host ''

$larpExe = Find-LarpExe
if (-not $larpExe) {
    Write-Host '[ERROR] Could not find bin\larp.exe or bin\larp-diag.exe.' -ForegroundColor Red
    Write-Host '        Download the Normal build from the launcher first.' -ForegroundColor Yellow
    exit 1
}
Write-Host "Using executable : $larpExe"

$isAdmin = Test-IsAdmin
if (-not $isAdmin) {
    Write-Host ''
    Write-Host '[!] NOTICE: This script is NOT running as Administrator.' -ForegroundColor Yellow
    Write-Host '    NVIDIA driver profiles require Administrator rights to save changes.' -ForegroundColor Yellow
    Write-Host '    (You can right-click Fix-NvidiaShaderHeap.cmd -> "Run as administrator",' -ForegroundColor Yellow
    Write-Host '     or press Y below to elevate automatically via Windows UAC.)' -ForegroundColor Yellow
    Write-Host ''
}

$gpu = Get-NvidiaGpuInfo
$recMb = 2048
if ($gpu) {
    Write-Host ("Detected GPU     : {0} ({1} GB / {2} MiB VRAM via {3})" -f $gpu.Name, $gpu.VramGb, $gpu.VramMb, $gpu.Source) -ForegroundColor Green
    if ($gpu.VramGb -lt 11.5) {
        $recMb = 1024
    } else {
        $recMb = 2048
    }
    Write-Host ("Recommended heap : {0} MiB (1024 MiB for 8-10 GB cards; 2048 MiB for 12 GB+ cards)" -f $recMb) -ForegroundColor Green
} else {
    Write-Host '[!] Could not auto-detect an NVIDIA GPU VRAM size.' -ForegroundColor Yellow
    Write-Host '    If you have an NVIDIA GPU, enter your VRAM size below (e.g., 8, 12, 16, 24).' -ForegroundColor Yellow
    $vramInput = Read-Host 'Enter your NVIDIA GPU VRAM in GB (or press Enter for 12 GB default)'
    if ([string]::IsNullOrWhiteSpace($vramInput)) {
        $recMb = 2048
    } elseif ([double]::TryParse($vramInput, [ref]$null) -and ([double]$vramInput) -lt 11.5) {
        $recMb = 1024
    } else {
        $recMb = 2048
    }
}

Write-Host ''
Write-Host 'Current NVIDIA driver profile status:' -ForegroundColor Cyan
& $larpExe nv-profile
Write-Host ''

if ($Status) {
    exit $LASTEXITCODE
}

function ConvertTo-PsSingleQuotedLiteral([string]$Value) {
    if ($null -eq $Value) { return "''" }
    return "'" + $Value.Replace("'", "''") + "'"
}

if ($Remove) {
    if (-not $isAdmin) {
        Write-Host 'Re-launching as Administrator to remove profile...' -ForegroundColor Yellow
        $qScript = ConvertTo-PsSingleQuotedLiteral $PSCommandPath
        $rmCmd = "& $qScript -Remove"
        $rmEnc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($rmCmd))
        Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $rmEnc"
        exit 0
    }
    & $larpExe nv-profile --remove
    exit $LASTEXITCODE
}

Write-Host 'Choose an action:' -ForegroundColor Cyan
Write-Host "  [Y] Apply recommended setting ($recMb MiB + DXCache Isolation)  <-- default"
Write-Host '  [1] Apply 1024 MiB + DXCache Isolation (recommended for 8-10 GB VRAM cards)'
Write-Host '  [2] Apply 2048 MiB + DXCache Isolation (recommended for 12 GB+ VRAM cards)'
Write-Host '  [H] Apply recommended shader heap ONLY (no DXCache change)'
Write-Host '  [R] Remove profile (restore NVIDIA default 512 MiB)'
Write-Host '  [Q] Cancel / Quit'
Write-Host ''
$choice = Read-Host "Selection [Y/1/2/H/R/Q] (Enter = Y)"
if ([string]::IsNullOrWhiteSpace($choice)) { $choice = 'Y' }

$action = $null
$targetMb = $recMb
$isolateDx = $true
switch ($choice.Trim().ToUpperInvariant()) {
    'Y' { $action = 'install'; $targetMb = $recMb; $isolateDx = $true }
    '1' { $action = 'install'; $targetMb = 1024; $isolateDx = $true }
    '2' { $action = 'install'; $targetMb = 2048; $isolateDx = $true }
    'H' { $action = 'install'; $targetMb = $recMb; $isolateDx = $false }
    'R' { $action = 'remove' }
    'Q' { Write-Host 'Cancelled.'; exit 0 }
    default { Write-Host "Unrecognized choice '$choice'. Cancelled." -ForegroundColor Yellow; exit 0 }
}

$diagExe = Join-Path $RepoRoot 'bin\larp-diag.exe'
$exeArgs = @()
if ($action -eq 'install') {
    $exeArgs += @('nv-profile', '--mb', "$targetMb")
    if ($isolateDx) {
        $exeArgs += @('--isolate-dxcache', '--dxcache-mb', 'unlimited')
    }
    if ((Test-Path -LiteralPath $diagExe -PathType Leaf) -and -not $larpExe.EndsWith('larp-diag.exe', [System.StringComparison]::OrdinalIgnoreCase)) {
        $exeArgs += @('--exe', 'larp-diag.exe')
    }
} else {
    $exeArgs += @('nv-profile', '--remove')
}
$cacheDir = Join-Path $RepoRoot 'cache'

if (-not $isAdmin) {
    Write-Host ''
    Write-Host 'Administrator privilege is required to save the NVIDIA driver profile.' -ForegroundColor Yellow
    $elev = Read-Host 'Request UAC elevation now and run the command? [Y/n]'
    if ([string]::IsNullOrWhiteSpace($elev) -or $elev.Trim().ToUpperInvariant() -eq 'Y') {
        $qCache = ConvertTo-PsSingleQuotedLiteral $cacheDir
        $qExe = ConvertTo-PsSingleQuotedLiteral $larpExe
        $qArgs = ($exeArgs | ForEach-Object { ConvertTo-PsSingleQuotedLiteral $_ }) -join ' '
        $psCmd = "`$env:LARP_CACHE_DIR = $qCache; & $qExe $qArgs; `$rc = `$LASTEXITCODE; Write-Host ''; Write-Host 'Verification:'; & $qExe nv-profile; Write-Host ''; if (`$rc -ne 0) { Write-Host ('NVIDIA profile update failed (exit code ' + `$rc + '). Review the message above.') -ForegroundColor Red }; Read-Host 'Press Enter to close'; exit `$rc"
        $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($psCmd))
        Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc"
        exit 0
    } else {
        Write-Host 'Please right-click Fix-NvidiaShaderHeap.cmd and choose "Run as administrator".' -ForegroundColor Yellow
        exit 1
    }
}

Write-Host ''
$env:LARP_CACHE_DIR = $cacheDir
if ($action -eq 'remove') {
    & $larpExe @exeArgs
} else {
    Write-Host ("Applying NVIDIA shader heap = $targetMb MiB" + $(if ($isolateDx) { ' + isolated unlimited DXCache' } else { '' }) + '...') -ForegroundColor Cyan
    & $larpExe @exeArgs
}

Write-Host ''
Write-Host 'Updated status:' -ForegroundColor Cyan
& $larpExe nv-profile
