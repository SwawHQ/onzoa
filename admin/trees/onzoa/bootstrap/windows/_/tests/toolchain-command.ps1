[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-ToolchainCommandTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Toolchain command test failed: $Message"
    }
}

$WindowsRoot = Split-Path -Path $PSScriptRoot -Parent
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $WindowsRoot 'builder\process.ps1')
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')
$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$Before = [Environment]::GetEnvironmentVariable('RUSTFLAGS', 'Process')
[Environment]::SetEnvironmentVariable('RUSTFLAGS', 'ambient-test', 'Process')
try {
    $Setup = @(& (Join-Path $ToolchainRoot 'setup\_\main.ps1'))
    Assert-ToolchainCommandTest `
        -Condition ($Setup.Count -eq 2 -and
            $Setup[0] -cmatch '^onzoa/toolchain/rust \S+ ready [a-f0-9]{7,12}$' -and
            $Setup[1] -cmatch '^onzoa/toolchain/msvc \S+ ready [a-f0-9]{7,12}$') `
        -Message 'setup must report both versions and payload locators'
    $Success = Invoke-OnzoaCapturedProcess `
        -Executable ([Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) `
        -Arguments @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass',
            '-File', (Join-Path $ToolchainRoot 'run\_\main.ps1'),
            'cargo', '--version'
        ) `
        -WorkingDirectory $DataRepo `
        -TimeoutSeconds 60
    Assert-ToolchainCommandTest `
        -Condition ($Success.ExitCode -eq 0 -and
            $Success.Output -cmatch '^cargo [0-9]') `
        -Message 'tool command did not preserve Cargo success semantics'
    $Failure = Invoke-OnzoaCapturedProcess `
        -Executable ([Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) `
        -Arguments @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass',
            '-File', (Join-Path $ToolchainRoot 'run\_\main.ps1'),
            'cargo', 'metadata',
            '--manifest-path', 'Z:\definitely-missing\Cargo.toml',
            '--format-version', '1'
        ) `
        -WorkingDirectory $DataRepo `
        -TimeoutSeconds 60
    Assert-ToolchainCommandTest `
        -Condition ($Failure.ExitCode -eq 101 -and
            $Failure.Error -notlike '*Exception:*') `
        -Message 'tool command did not preserve Cargo failure semantics'
    Assert-ToolchainCommandTest `
        -Condition (
            [Environment]::GetEnvironmentVariable(
                'RUSTFLAGS',
                'Process'
            ) -ceq 'ambient-test'
        ) `
        -Message 'tool command failed or mutated its parent environment'
} finally {
    [Environment]::SetEnvironmentVariable('RUSTFLAGS', $Before, 'Process')
}

Write-Host '[PASS] Windows Bootstrap toolchain commands' -ForegroundColor Green
