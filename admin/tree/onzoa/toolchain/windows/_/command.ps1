Set-StrictMode -Version 2.0

$BootstrapRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\bootstrap\windows\_'))
. (Join-Path $BootstrapRoot 'builder\context.ps1')
. (Join-Path $BootstrapRoot 'builder\contract.ps1')
. (Join-Path $PSScriptRoot 'lifecycle.ps1')

$Contract = Read-OnzoaWindowsBootstrapContract -Path (Join-Path $BootstrapRoot 'contract.json')
$RepositoryRoot = Assert-OnzoaRepositoryRootPathBudget -RepositoryRoot (& (Join-Path $BootstrapRoot 'root.ps1'))
$Context = New-OnzoaWindowsBootstrapContext -DataRepo (Join-Path $RepositoryRoot 'data.repo')

function Format-OnzoaToolchainStatus {
    param($Release, [ValidateSet('ready', 'verified')][string]$Status)

    $Manifest = $Release.Manifest
    return "$($Manifest.tool) $($Manifest.version) $Status $($Manifest.payload.locator)"
}
