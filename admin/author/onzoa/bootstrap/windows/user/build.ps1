[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$CompilerPath,
    [Parameter(Mandatory = $true)][string]$LinkerPath,
    [Collections.IDictionary]$EnvironmentVariables = @{},
    [string[]]$UnsetEnvironmentVariables = @(),
    [IO.FileStream]$CandidateLifecycleLock = $null
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'candidate-build.ps1')

$RepositoryRoot = Assert-OnzoaRepositoryRootPathBudget `
    -RepositoryRoot (Join-Path $PSScriptRoot '..\..\..\..\..\..')
$Context = New-OnzoaWindowsBootstrapContext `
    -DataRepo (Join-Path $RepositoryRoot 'data.repo')
Invoke-OnzoaWindowsUserCliCandidateBuild `
    -Context $Context `
    -CompilerPath $CompilerPath `
    -LinkerPath $LinkerPath `
    -EnvironmentVariables $EnvironmentVariables `
    -UnsetEnvironmentVariables $UnsetEnvironmentVariables `
    -CandidateLifecycleLock $CandidateLifecycleLock
