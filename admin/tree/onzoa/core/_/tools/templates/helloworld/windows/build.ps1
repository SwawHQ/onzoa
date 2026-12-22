[CmdletBinding(DefaultParameterSetName = 'Build')]
param(
    [Parameter(Mandatory = $true)][string]$PlatformTargetId,
    [Parameter(Mandatory = $true, ParameterSetName = 'Read')][switch]$ContractOnly,
    [Parameter(Mandatory = $true, ParameterSetName = 'Build')][hashtable]$Build
)

$ErrorActionPreference = 'Stop'

$Contract = Read-OnzoaRustToolContract -Path (Join-Path $PSScriptRoot 'contract.json') `
    -PlatformTargetId $PlatformTargetId -BuildGroup tools `
    -ToolId 'onzoa/templates/helloworld' -Package 'onzoa-helloworld' -Artifact 'helloworld.exe'
if ($ContractOnly) { return $Contract }

Invoke-OnzoaRustCandidateBuild -Contract $Contract @Build
