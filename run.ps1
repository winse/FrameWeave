[CmdletBinding()]
param(
    [ValidateSet('menu', 'run', 'mcp', 'analyze', 'test', 'build-debug', 'build-release')]
    [string]$Action = 'menu',
    [string]$DataRoot = ''
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path -LiteralPath $PSScriptRoot).Path

if ([string]::IsNullOrWhiteSpace($DataRoot)) {
    $DataRoot = $env:FRAMEWEAVE_ROOT
}
if ([string]::IsNullOrWhiteSpace($DataRoot)) {
    $DataRoot = $env:BOOTCAMP_VIDEO_ROOT
}
if ([string]::IsNullOrWhiteSpace($DataRoot)) {
    $DataRoot = Join-Path $ProjectRoot 'data\palantir-bootcamp-videos'
}
$DataRoot = $DataRoot.Trim()

function Write-Section {
    param([string]$Title)
    Write-Host ''
    Write-Host ('=' * 72) -ForegroundColor DarkGray
    Write-Host $Title -ForegroundColor Cyan
    Write-Host ('=' * 72) -ForegroundColor DarkGray
}

function Require-Command {
    param([string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Command '$Name' was not found. Install Flutter/Dart and add them to PATH."
    }
}

function Invoke-Checked {
    param(
        [string]$Command,
        [string[]]$Arguments = @()
    )

    Write-Host ''
    Write-Host ('> {0} {1}' -f $Command, ($Arguments -join ' ')) -ForegroundColor Yellow
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed with exit code $LASTEXITCODE."
    }
}

function Set-WorkspaceEnvironment {
    param([switch]$Quiet)
    $env:FRAMEWEAVE_ROOT = $DataRoot
    if (-not $Quiet) {
        Write-Host "Workspace: $DataRoot" -ForegroundColor DarkCyan
    }
}

function Run-Desktop {
    Require-Command 'flutter'
    Set-WorkspaceEnvironment
    Write-Section 'Start FrameWeave Studio - Windows Debug'
    Invoke-Checked 'flutter' @('run', '-d', 'windows')
}

function Run-Mcp {
    Require-Command 'dart'
    Set-WorkspaceEnvironment -Quiet
    & dart run bin/frameweave_studio_mcp.dart "--root=$DataRoot"
    if ($LASTEXITCODE -ne 0) {
        throw "MCP server failed with exit code $LASTEXITCODE."
    }
}

function Analyze-Project {
    Require-Command 'dart'
    Write-Section 'Dart analyze'
    Push-Location $ProjectRoot
    try {
        Invoke-Checked 'dart' @('analyze')
    }
    finally {
        Pop-Location
    }
}

function Test-Project {
    Require-Command 'flutter'
    Write-Section 'Flutter tests'
    Push-Location $ProjectRoot
    try {
        Invoke-Checked 'flutter' @('test', '--no-pub')
    }
    finally {
        Pop-Location
    }
}

function Build-Windows {
    param([ValidateSet('debug', 'release')][string]$Mode)
    Require-Command 'flutter'
    Write-Section ("Build Windows {0}" -f $Mode)
    Push-Location $ProjectRoot
    try {
        Invoke-Checked 'flutter' @('build', 'windows', "--$Mode")
        $outputPath = Join-Path $ProjectRoot ("build\windows\x64\runner\{0}\FrameWeaveStudio.exe" -f (Get-Cap $Mode))
        if (Test-Path -LiteralPath $outputPath) {
            Write-Host "Build output: $outputPath" -ForegroundColor Green
        }
    }
    finally {
        Pop-Location
    }
}

function Get-Cap {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return $Value }
    return $Value.Substring(0, 1).ToUpperInvariant() + $Value.Substring(1)
}

function Show-Menu {
    while ($true) {
        Write-Section 'FrameWeave Studio'
        Write-Host "Project: $ProjectRoot"
        Write-Host "Workspace: $DataRoot"
        Write-Host ''
        Write-Host '[1] Run desktop app (Windows Debug)'
        Write-Host '[2] Run MCP (stdio)'
        Write-Host '[3] Dart analyze'
        Write-Host '[4] Flutter test --no-pub'
        Write-Host '[5] Build Windows Debug'
        Write-Host '[6] Build Windows Release'
        Write-Host '[0] Exit'
        Write-Host ''

        $choice = Read-Host 'Select an action'
        try {
            switch ($choice) {
                '1' { Run-Desktop }
                '2' { Run-Mcp }
                '3' { Analyze-Project }
                '4' { Test-Project }
                '5' { Build-Windows 'debug' }
                '6' { Build-Windows 'release' }
                '0' { return }
                default { Write-Host 'Invalid option.' -ForegroundColor Red; continue }
            }
            Write-Host ''
            Write-Host 'Action completed. Press Enter to return to the menu.' -ForegroundColor Green
        }
        catch {
            Write-Host ''
            Write-Host "Action failed: $($_.Exception.Message)" -ForegroundColor Red
            Write-Host 'Press Enter to return to the menu.'
        }
        [void](Read-Host)
    }
}

Push-Location $ProjectRoot
try {
    switch ($Action) {
        'menu' { Show-Menu }
        'run' { Run-Desktop }
        'mcp' { Run-Mcp }
        'analyze' { Analyze-Project }
        'test' { Test-Project }
        'build-debug' { Build-Windows 'debug' }
        'build-release' { Build-Windows 'release' }
    }
}
finally {
    Pop-Location
}
