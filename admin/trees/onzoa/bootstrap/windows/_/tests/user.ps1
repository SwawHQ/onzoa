[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-UserCliTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "User CLI test failed: $Message"
    }
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $WindowsRoot 'builder\context.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'builder\process.ps1')
. (Join-Path $WindowsRoot 'builder\build\candidate.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $ToolchainRoot '_\environment.ps1')
. (Join-Path $WindowsRoot 'user\contract.ps1')
. (Join-Path $WindowsRoot 'user\candidate-build.ps1')
. (Join-Path $PSScriptRoot 'pe-imports.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')

$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
try {
    $SharedContext = New-OnzoaWindowsBootstrapContext `
        -DataRepo $DataRepo
    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $WindowsRoot 'contract.json')
    $Toolchain = Get-OnzoaValidToolchain `
        -Context $SharedContext `
        -Contract $PlatformContract
    if ($null -eq $Toolchain) {
        throw 'User CLI test requires the Contract toolchain to be installed.'
    }
    $Plan = Get-OnzoaToolchainEnvironment `
        -Context $SharedContext `
        -Contract $PlatformContract `
        -Toolchain $Toolchain
    $TestContext = New-OnzoaWindowsBootstrapContext -DataRepo $TestRoot
    $CandidateRoot = Invoke-OnzoaWindowsUserCliCandidateBuild `
        -Context $TestContext `
        -CompilerPath $Plan.CompilerPath `
        -LinkerPath $Plan.LinkerPath `
        -EnvironmentVariables $Plan.EnvironmentVariables `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables |
        Select-Object -Last 1
    $UserCliContract = Read-OnzoaWindowsUserCliContract `
        -Path (Join-Path $WindowsRoot 'user\contract.json') `
        -PlatformTargetId $PlatformContract.PlatformTargetId
    $BuildRoot = Join-Path $TestContext.BuildRoot 'user'
    $Candidate = Read-OnzoaBootstrapCandidate `
        -CandidateRoot ([string]$CandidateRoot) `
        -Contract $UserCliContract `
        -BuildRoot $BuildRoot
    $Artifact = Get-Item -LiteralPath $Candidate.ArtifactPath
    Assert-UserCliTest `
        -Condition (
            $Artifact.Name -ceq 'user.exe' -and
            $Artifact.Length -gt 0 -and
            $Artifact.Length -le $UserCliContract.MaximumBytes
        ) `
        -Message 'User CLI build did not produce a valid Candidate'
    [void](Assert-OnzoaNoExternalCrtImports `
        -ArtifactPath $Candidate.ArtifactPath `
        -LinkerPath $Plan.LinkerPath `
        -EnvironmentVariables $Plan.EnvironmentVariables `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables)

    $Result = Invoke-OnzoaCapturedProcess `
        -Executable $Candidate.ArtifactPath `
        -Arguments @() `
        -WorkingDirectory (Split-Path $Candidate.ArtifactPath -Parent)
    Assert-UserCliTest `
        -Condition (
            $Result.ExitCode -eq 1 -and
            $Result.Error -ceq
                '[ERROR] User CLI is not installed in OnzoaRoot.'
        ) `
        -Message 'uninstalled User CLI did not fail explicitly'

    $Implementation = @($UserCliContract.Sources | ForEach-Object {
        [IO.File]::ReadAllText((Join-Path $RepositoryRoot "admin\trees\onzoa\core\user\_\$_"))
    }) -join "`n"
    Assert-UserCliTest `
        -Condition (
            $Implementation -notmatch (
                'SWAWKIT|PowerShell|core\.release|' +
                'bootstrap\\windows'
            )
        ) `
        -Message 'deferred runtime or legacy Bootstrap behavior leaked in'
} finally {
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}

Write-Host '[PASS] Windows User CLI build' `
    -ForegroundColor Green
