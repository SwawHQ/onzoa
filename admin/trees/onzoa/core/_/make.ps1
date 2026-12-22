[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$BuildScript
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\bootstrap\windows\_'))
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\command.ps1')
. (Join-Path $ToolchainRoot '_\environment.ps1')
. (Join-Path $WindowsRoot 'tool-publication.ps1')

$Platform = $Contract.PlatformTargetId
$ProductContract = & $BuildScript -PlatformTargetId $Platform -ContractOnly
$Toolchain = Get-OnzoaBootstrapToolchain -Context $Context -Contract $Contract
$Plan = Get-OnzoaToolchainEnvironment -Context $Context -Contract $Contract -Toolchain $Toolchain

# Hold the lifecycle lock until the immutable candidate has been consumed.
$Lock = Enter-OnzoaCandidateLifecycleLock -Context $Context -PlatformTargetId $Platform
try {
    $CandidateRoot = Invoke-OnzoaWindowsProductBuild -ScriptPath $BuildScript `
        -PlatformTargetId $Platform -Context $Context -Plan $Plan -CandidateLifecycleLock $Lock.Stream
    $Candidate = Read-OnzoaBootstrapCandidate -CandidateRoot $CandidateRoot `
        -Contract $ProductContract -BuildRoot (Join-Path $Context.BuildRoot $ProductContract.BuildGroup)
    if ($ProductContract.BuildGroup -eq 'user') {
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
