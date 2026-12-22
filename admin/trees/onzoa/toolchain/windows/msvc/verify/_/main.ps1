[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\..\..\_\command.ps1')
$Release = Get-OnzoaToolchainComponent -Context $Context -Contract $Contract -Name msvc -Full
Format-OnzoaToolchainStatus $Release verified
