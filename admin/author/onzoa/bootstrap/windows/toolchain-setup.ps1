[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'builder\context.ps1')
. (Join-Path $PSScriptRoot 'builder\contract.ps1')
. (Join-Path $PSScriptRoot 'builder\path-budget.ps1')
. (Join-Path $PSScriptRoot 'toolchain\lifecycle.ps1')

$Contract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $PSScriptRoot 'contract.json')
$RepositoryRoot = Assert-OnzoaRepositoryRootPathBudget `
    -RepositoryRoot (Join-Path $PSScriptRoot '..\..\..\..\..')
$Context = New-OnzoaWindowsBootstrapContext `
    -DataRepo (Join-Path $RepositoryRoot 'data.repo')
Write-Output (Get-OnzoaBootstrapToolchain `
    -Context $Context `
    -Contract $Contract)
