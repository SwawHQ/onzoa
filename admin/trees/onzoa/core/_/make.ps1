[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('host', 'admin', 'dev', 'user')]
    [string]$Product
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\bootstrap\windows\_'))
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\command.ps1')
. (Join-Path $ToolchainRoot '_\environment.ps1')
. (Join-Path $WindowsRoot 'tool-publication.ps1')

$Adapter = if ($Product -in 'admin', 'dev') { 'tools' } else { $Product }
$AdapterRoot = Join-Path $WindowsRoot $Adapter
. (Join-Path $AdapterRoot 'candidate-build.ps1')
$Platform = $Contract.PlatformTargetId
$ContractPath = Join-Path $AdapterRoot 'contract.json'
$Toolchain = Get-OnzoaBootstrapToolchain -Context $Context -Contract $Contract
$Plan = Get-OnzoaToolchainEnvironment -Context $Context -Contract $Contract -Toolchain $Toolchain

# Hold the lifecycle lock until the immutable candidate has been consumed.
$Lock = Enter-OnzoaCandidateLifecycleLock -Context $Context -PlatformTargetId $Platform
try {
    $Build = @{
        Context = $Context
        EnvironmentVariables = $Plan.EnvironmentVariables
        UnsetEnvironmentVariables = $Plan.UnsetEnvironmentVariables
        CandidateLifecycleLock = $Lock.Stream
    }
    switch ($Adapter) {
        'host' {
            $ProductContract = Read-OnzoaWindowsHostContract $ContractPath $Platform
            $CandidateRoot = Invoke-OnzoaWindowsHostCandidateBuild @Build -CargoPath $Plan.CargoPath
        }
        'tools' {
            $ToolId = "onzoa/core/$Product"
            $MatchesForTool = @(Read-OnzoaWindowsToolContracts $ContractPath $Platform |
                Where-Object { $_.ToolId -ceq $ToolId })
            if ($MatchesForTool.Count -ne 1) { throw "Missing unique contract for $ToolId." }
            $ProductContract = $MatchesForTool[0]
            $CandidateRoot = Invoke-OnzoaWindowsToolsCandidateBuild @Build `
                -CargoPath $Plan.CargoPath -ToolId $ToolId
        }
        'user' {
            $ProductContract = Read-OnzoaWindowsUserCliContract $ContractPath $Platform
            $CandidateRoot = Invoke-OnzoaWindowsUserCliCandidateBuild @Build `
                -CompilerPath $Plan.CompilerPath -LinkerPath $Plan.LinkerPath
        }
    }
    $Candidate = Read-OnzoaBootstrapCandidate -CandidateRoot $CandidateRoot `
        -Contract $ProductContract -BuildRoot (Join-Path $Context.BuildRoot $Adapter)
    if ($Product -eq 'user') {
        # Only Bootstrap or Admin can install a user CLI.
        Write-Output $Candidate.ArtifactPath
        return
    }
    $Artifact = [pscustomobject]@{
        Name = $Candidate.Name
        Path = $Candidate.ArtifactPath
        Length = $Candidate.Length
        Sha256 = $Candidate.Sha256
    }
    $Release = Publish-OnzoaWindowsToolArtifacts -Context $Context -Contracts @($ProductContract) `
        -Artifacts @($Artifact) -PlatformTargetId $Platform
    Write-Output "$($Release.ToolId) $($Release.Version) $($Release.ExecutablePath)"
} finally {
    Exit-OnzoaCandidateLifecycleLock -LockHandle $Lock
}
