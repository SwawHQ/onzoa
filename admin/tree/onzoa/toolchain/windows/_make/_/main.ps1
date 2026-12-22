[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\..\_\command.ps1')
$Toolchain = Get-OnzoaBootstrapToolchain -Context $Context -Contract $Contract
Format-OnzoaToolchainStatus $Toolchain.Rust ready
Format-OnzoaToolchainStatus $Toolchain.Msvc ready
