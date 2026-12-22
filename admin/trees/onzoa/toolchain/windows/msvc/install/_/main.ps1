[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\..\..\_\command.ps1')
Assert-OnzoaToolchainInstallPathBudget -Context $Context -Contract $Contract
$Release = Get-OnzoaToolchainComponent -Context $Context -Contract $Contract -Name msvc -Install
Format-OnzoaToolchainStatus $Release ready
