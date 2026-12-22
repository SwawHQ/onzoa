[CmdletBinding(DefaultParameterSetName = 'Build')]
param(
    [Parameter(Mandatory = $true)][string]$PlatformTargetId,
    [Parameter(Mandatory = $true, ParameterSetName = 'Read')][switch]$ContractOnly,
    [Parameter(Mandatory = $true, ParameterSetName = 'Build')][hashtable]$Build
)

$ErrorActionPreference = 'Stop'

$Contract = Read-OnzoaRustToolContract -Path (Join-Path $PSScriptRoot 'contract.json') `
    -PlatformTargetId $PlatformTargetId -BuildGroup host `
    -ToolId 'onzoa/core/host' -Package 'onzoa-host' -Artifact 'onzoa-host.exe'
if ($ContractOnly) { return $Contract }

Invoke-OnzoaRustCandidateBuild -Contract $Contract @Build
