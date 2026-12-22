Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\builder\context.ps1')
. (Join-Path $PSScriptRoot '..\builder\contract.ps1')
. (Join-Path $PSScriptRoot '..\builder\process.ps1')
. (Join-Path $PSScriptRoot '..\builder\path-budget.ps1')
. (Join-Path $PSScriptRoot '..\builder\build\candidate.ps1')
. (Join-Path $PSScriptRoot '..\builder\build\cargo.ps1')
. (Join-Path $PSScriptRoot 'contract.ps1')

$script:OnzoaWindowsHostRoot = $PSScriptRoot

function Invoke-OnzoaWindowsHostCandidateBuild {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][string]$CargoPath,
        [Collections.IDictionary]$EnvironmentVariables = @{},
        [string[]]$UnsetEnvironmentVariables = @(),
        [IO.FileStream]$CandidateLifecycleLock = $null
    )

    $HostRoot = $script:OnzoaWindowsHostRoot
    $RepositoryRoot = Assert-OnzoaRepositoryRootPathBudget `
        -RepositoryRoot (& (Join-Path $HostRoot '..\root.ps1'))
    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $HostRoot '..\contract.json')
    $Contract = Read-OnzoaWindowsHostContract `
        -Path (Join-Path $HostRoot 'contract.json') `
        -PlatformTargetId $PlatformContract.PlatformTargetId
    $BuildRoot = Assert-OnzoaPathInsideRoot `
        -Path (Join-Path $Context.BuildRoot 'host') `
        -Root $Context.BuildRoot `
        -Activity 'building the Windows Host candidate'
    [void][IO.Directory]::CreateDirectory($BuildRoot)
    $CargoPath = Get-OnzoaFullPath -Path $CargoPath
    [void](Assert-OnzoaRegularFile `
        -Path $CargoPath `
        -Description 'Cargo executable')
    $WorkspaceManifest = Join-Path $RepositoryRoot 'admin\trees\onzoa\core\_\Cargo.toml'
    [void](Assert-OnzoaRegularFile `
        -Path $WorkspaceManifest `
        -Description 'Core Rust workspace manifest' `
        -MaximumBytes 1MB)

    $LifecycleLock = Enter-OnzoaCandidateLifecycleLock `
        -Context $Context `
        -PlatformTargetId $Contract.PlatformTargetId `
        -ExistingLock $CandidateLifecycleLock
    $BuildLock = $null
    try {
        $BuildLock = Enter-OnzoaFileLock `
            -Path (Join-Path $Context.LockRoot (
                "build-host-$($Contract.PlatformTargetId).lock"
            )) `
            -ControlledRoot $Context.DataRepo `
            -TimeoutSeconds 1800
        Assert-OnzoaCargoBuildPathBudget `
            -TargetRoot $BuildRoot `
            -Contract $Contract `
            -CargoPath $CargoPath `
            -ManifestPath $WorkspaceManifest `
            -WorkingDirectory (Join-Path $RepositoryRoot 'admin\trees\onzoa\core\_')
        $RustTargetConfiguration = Get-OnzoaCargoReleaseConfiguration -RepositoryRoot $RepositoryRoot `
            -PlatformTargetId $Contract.PlatformTargetId `
            -EnvironmentVariables $EnvironmentVariables
        $Result = Invoke-OnzoaCapturedProcess `
            -Executable $CargoPath `
            -Arguments @(
                '--config', $RustTargetConfiguration,
                'build', '--locked', '--release',
                '--package', $Contract.ProductPackage,
                '--manifest-path', $WorkspaceManifest,
                '--target', $Contract.PlatformTargetId,
                '--target-dir', $BuildRoot
            ) `
            -WorkingDirectory (Join-Path $RepositoryRoot 'admin\trees\onzoa\core\_') `
            -EnvironmentVariables $EnvironmentVariables `
            -UnsetEnvironmentVariables $UnsetEnvironmentVariables `
            -TimeoutSeconds 1800
        if ($Result.ExitCode -ne 0) {
            throw (
                'Host Cargo build failed with exit code ' +
                "$($Result.ExitCode). $($Result.Error) $($Result.Output)"
            ).Trim()
        }
        [void](Assert-OnzoaNativeTreePathBudget `
            -Root $BuildRoot `
            -Description 'Host Cargo output path')
        $ArtifactPath = Join-Path $BuildRoot (
            "$($Contract.PlatformTargetId)\release\$($Contract.BuildBinary)"
        )
        $Artifact = Assert-OnzoaRegularFile `
            -Path $ArtifactPath `
            -Description 'Built Windows Host artifact' `
            -MaximumBytes $Contract.MaximumBytes
        if ([long]$Artifact.Length -le 0) {
            throw 'Built Windows Host artifact is empty.'
        }
        $CandidateRoot = Publish-OnzoaBootstrapCandidate `
            -ArtifactPath $ArtifactPath `
            -Contract $Contract `
            -BuildRoot $BuildRoot `
            -ControlledRoot $Context.BuildRoot
        Write-Host "[BUILT] $ArtifactPath" -ForegroundColor Green
        Write-Output $CandidateRoot
    } finally {
        if ($null -ne $BuildLock) {
            $BuildLock.Dispose()
        }
        Exit-OnzoaCandidateLifecycleLock -LockHandle $LifecycleLock
    }
}
