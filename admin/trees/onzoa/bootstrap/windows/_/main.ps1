[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'builder\context.ps1')
. (Join-Path $PSScriptRoot 'builder\contract.ps1')
. (Join-Path $PSScriptRoot 'builder\path-budget.ps1')
. (Join-Path $PSScriptRoot 'builder\process.ps1')
$ToolchainRoot = & (Join-Path $PSScriptRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $ToolchainRoot '_\environment.ps1')
. (Join-Path $PSScriptRoot 'publication.ps1')
. (Join-Path $PSScriptRoot 'tool-publication.ps1')
. (Join-Path $PSScriptRoot 'admin-initialization.ps1')

$PlatformContract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $PSScriptRoot 'contract.json')
$RepositoryRoot = Assert-OnzoaRepositoryRootPathBudget `
    -RepositoryRoot (& (Join-Path $PSScriptRoot 'root.ps1'))
$Context = New-OnzoaWindowsBootstrapContext `
    -DataRepo (Join-Path $RepositoryRoot 'data.repo')
$ToolContracts = @(Read-OnzoaWindowsToolContracts `
    -Path (Join-Path $PSScriptRoot 'tools\contract.json') `
    -PlatformTargetId $PlatformContract.PlatformTargetId)
$HostContract = Read-OnzoaWindowsHostContract `
    -Path (Join-Path $PSScriptRoot 'host\contract.json') `
    -PlatformTargetId $PlatformContract.PlatformTargetId
$StartupToolContracts = @($ToolContracts; $HostContract)

$Toolchain = Get-OnzoaBootstrapToolchain `
    -Context $Context `
    -Contract $PlatformContract
$Plan = Get-OnzoaToolchainEnvironment `
    -Context $Context `
    -Contract $PlatformContract `
    -Toolchain $Toolchain
$LifecycleLock = Enter-OnzoaCandidateLifecycleLock `
    -Context $Context `
    -PlatformTargetId $PlatformContract.PlatformTargetId
try {
    $ToolsBuildResults = @(& (Join-Path $PSScriptRoot 'tools\build.ps1') `
        -CargoPath $Plan.CargoPath `
        -EnvironmentVariables $Plan.EnvironmentVariables `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables `
        -CandidateLifecycleLock $LifecycleLock.Stream)
    if ($ToolsBuildResults.Count -ne $ToolContracts.Count -or
        @($ToolsBuildResults | Where-Object {
            [string]::IsNullOrWhiteSpace([string]$_)
        }).Count -ne 0) {
        throw 'Tools build must return every immutable Candidate root.'
    }
    $HostBuildResults = @(& (Join-Path $PSScriptRoot 'host\build.ps1') `
        -CargoPath $Plan.CargoPath `
        -EnvironmentVariables $Plan.EnvironmentVariables `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables `
        -CandidateLifecycleLock $LifecycleLock.Stream)
    if ($HostBuildResults.Count -ne 1 -or
        [string]::IsNullOrWhiteSpace([string]$HostBuildResults[0])) {
        throw 'Host build must return one immutable Candidate root.'
    }
    $UserCliBuildResults = @(& (Join-Path $PSScriptRoot 'user\build.ps1') `
        -CompilerPath $Plan.CompilerPath `
        -LinkerPath $Plan.LinkerPath `
        -EnvironmentVariables $Plan.EnvironmentVariables `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables `
        -CandidateLifecycleLock $LifecycleLock.Stream)
    if ($UserCliBuildResults.Count -ne 1 -or
        [string]::IsNullOrWhiteSpace([string]$UserCliBuildResults[0])) {
        throw 'User CLI build must return one immutable Candidate root.'
    }
    $PublicationResults = @(Publish-OnzoaWindowsProducts `
        -Context $Context `
        -ToolsCandidateRoots ([string[]]$ToolsBuildResults) `
        -HostCandidateRoot ([string]$HostBuildResults[0]) `
        -UserCliCandidateRoot ([string]$UserCliBuildResults[0]) `
        -CandidateLifecycleLock $LifecycleLock.Stream)
    if ($PublicationResults.Count -ne 1) {
        throw 'Bootstrap publication must return exactly one Release.'
    }
    $Release = $PublicationResults[0]
    $ToolReleases = @(Publish-OnzoaWindowsBootstrapTools `
        -Context $Context `
        -BootstrapRelease $Release)
    if ($ToolReleases.Count -ne $StartupToolContracts.Count) {
        throw 'Bootstrap must publish every startup Tool Release.'
    }
    $HostToolReleases = @($ToolReleases | Where-Object {
        [string]$_.ToolId -ceq $HostContract.ToolId
    })
    if ($HostToolReleases.Count -ne 1) {
        throw 'Bootstrap must publish exactly one Host Tool Release.'
    }
    [void](Initialize-OnzoaWindowsAdmin `
        -Context $Context `
        -BootstrapRelease $Release `
        -HostToolRelease $HostToolReleases[0])
    Clear-OnzoaWindowsProductCandidates `
        -Context $Context `
        -CandidateLifecycleLock $LifecycleLock.Stream
    Write-Output $Release
} finally {
    Exit-OnzoaCandidateLifecycleLock -LockHandle $LifecycleLock
}
