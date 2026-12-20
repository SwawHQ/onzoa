Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'builder\context.ps1')
. (Join-Path $PSScriptRoot 'builder\contract.ps1')
. (Join-Path $PSScriptRoot 'builder\build\candidate.ps1')
. (Join-Path $PSScriptRoot 'builder\release\publication.ps1')
. (Join-Path $PSScriptRoot 'tools\contract.ps1')
. (Join-Path $PSScriptRoot 'host\contract.ps1')
. (Join-Path $PSScriptRoot 'user\contract.ps1')

$script:OnzoaWindowsPublicationRoot = $PSScriptRoot

function Get-OnzoaWindowsProductContracts {
    param(
        [Parameter(Mandatory = $true)][string]$WindowsRoot,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId
    )

    return @(
        Read-OnzoaWindowsToolContracts `
            -Path (Join-Path $WindowsRoot 'tools\contract.json') `
            -PlatformTargetId $PlatformTargetId
        Read-OnzoaWindowsHostContract `
            -Path (Join-Path $WindowsRoot 'host\contract.json') `
            -PlatformTargetId $PlatformTargetId
        Read-OnzoaWindowsUserCliContract `
            -Path (Join-Path $WindowsRoot 'user\contract.json') `
            -PlatformTargetId $PlatformTargetId
    )
}

function Publish-OnzoaWindowsProducts {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][string[]]$ToolsCandidateRoots,
        [Parameter(Mandatory = $true)][string]$HostCandidateRoot,
        [Parameter(Mandatory = $true)][string]$UserCliCandidateRoot,
        [IO.FileStream]$CandidateLifecycleLock = $null
    )

    $WindowsRoot = $script:OnzoaWindowsPublicationRoot
    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $WindowsRoot 'contract.json')
    $Contracts = @(Get-OnzoaWindowsProductContracts `
        -WindowsRoot $WindowsRoot `
        -PlatformTargetId $PlatformContract.PlatformTargetId)
    $ToolContracts = @(Read-OnzoaWindowsToolContracts `
        -Path (Join-Path $WindowsRoot 'tools\contract.json') `
        -PlatformTargetId $PlatformContract.PlatformTargetId)
    if ($ToolsCandidateRoots.Count -ne $ToolContracts.Count) {
        throw 'Windows publication requires every built-in tool Candidate.'
    }
    $CandidateRoots = @(
        $ToolsCandidateRoots
        $HostCandidateRoot
        $UserCliCandidateRoot
    )
    $ProductNames = @(
        @($ToolContracts | ForEach-Object { 'tools' })
        'host'
        'user'
    )
    $ConsumerLock = Enter-OnzoaCandidateConsumerLock `
        -Context $Context `
        -PlatformTargetId $PlatformContract.PlatformTargetId
    try {
        $LifecycleLock = Enter-OnzoaCandidateLifecycleLock `
            -Context $Context `
            -PlatformTargetId $PlatformContract.PlatformTargetId `
            -ExistingLock $CandidateLifecycleLock
        try {
            $Candidates = [Collections.Generic.List[object]]::new()
            for ($Index = 0; $Index -lt $Contracts.Count; $Index++) {
                $BuildRoot = Join-Path $Context.BuildRoot $ProductNames[$Index]
                $Candidates.Add((Read-OnzoaBootstrapCandidate `
                    -CandidateRoot $CandidateRoots[$Index] `
                    -Contract $Contracts[$Index] `
                    -BuildRoot $BuildRoot))
            }
            return Publish-OnzoaBootstrapRelease `
                -Context $Context `
                -Contracts $Contracts `
                -Candidates $Candidates.ToArray()
        } finally {
            Exit-OnzoaCandidateLifecycleLock -LockHandle $LifecycleLock
        }
    } finally {
        $ConsumerLock.Dispose()
    }
}

function Clear-OnzoaWindowsProductCandidates {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [IO.FileStream]$CandidateLifecycleLock = $null
    )

    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $script:OnzoaWindowsPublicationRoot 'contract.json')
    $LifecycleLock = Enter-OnzoaCandidateLifecycleLock `
        -Context $Context `
        -PlatformTargetId $PlatformContract.PlatformTargetId `
        -ExistingLock $CandidateLifecycleLock
    $CleanupLock = $null
    try {
        $CleanupLock = Enter-OnzoaCandidateCleanupLock `
            -Context $Context `
            -PlatformTargetId $PlatformContract.PlatformTargetId
        if ($null -eq $CleanupLock) {
            Write-Warning (
                'Published Windows Candidates are still in use; ' +
                'a later successful Bootstrap invocation will retry cleanup.'
            )
            return
        }
        $CandidateRoots = @('tools', 'host', 'user') | ForEach-Object {
            $BuildRoot = Assert-OnzoaPathInsideRoot `
                -Path (Join-Path $Context.BuildRoot $_) `
                -Root $Context.BuildRoot `
                -Activity 'planning Windows Candidate cleanup'
            Assert-OnzoaPathInsideRoot `
                -Path (Join-Path $BuildRoot 'candidates') `
                -Root $BuildRoot `
                -Activity 'planning Windows Candidate cleanup'
        }
        Remove-OnzoaControlledResidues `
            -ControlledRoot $Context.BuildRoot `
            -Paths $CandidateRoots `
            -Activity 'cleaning published Windows Candidates'
    } finally {
        if ($null -ne $CleanupLock) {
            $CleanupLock.Dispose()
        }
        Exit-OnzoaCandidateLifecycleLock -LockHandle $LifecycleLock
    }
}
