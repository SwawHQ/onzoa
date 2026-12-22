Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\builder\context.ps1')
. (Join-Path $PSScriptRoot '..\builder\contract.ps1')
. (Join-Path $PSScriptRoot '..\builder\process.ps1')
. (Join-Path $PSScriptRoot '..\builder\path-budget.ps1')
. (Join-Path $PSScriptRoot '..\builder\build\candidate.ps1')
. (Join-Path $PSScriptRoot '..\builder\build\cargo.ps1')
. (Join-Path $PSScriptRoot 'contract.ps1')

$script:OnzoaWindowsToolsRoot = $PSScriptRoot

function Invoke-OnzoaWindowsToolsCandidateBuild {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][string]$CargoPath,
        [Collections.IDictionary]$EnvironmentVariables = @{},
        [string[]]$UnsetEnvironmentVariables = @(),
        [IO.FileStream]$CandidateLifecycleLock = $null,
        [string]$ToolId = ''
    )

    $ToolsRoot = $script:OnzoaWindowsToolsRoot
    $RepositoryRoot = Assert-OnzoaRepositoryRootPathBudget `
        -RepositoryRoot (& (Join-Path $ToolsRoot '..\root.ps1'))
    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $ToolsRoot '..\contract.json')
    $Contracts = @(Read-OnzoaWindowsToolContracts `
        -Path (Join-Path $ToolsRoot 'contract.json') `
        -PlatformTargetId $PlatformContract.PlatformTargetId)
    if ($ToolId) {
        $Contracts = @($Contracts | Where-Object { $_.ToolId -ceq $ToolId })
        if ($Contracts.Count -ne 1) {
            throw "Expected a single Windows tool contract for $ToolId."
        }
    }
    $BuildRoot = Join-Path $Context.BuildRoot 'tools'
    $BuildRoot = Assert-OnzoaPathInsideRoot `
        -Path $BuildRoot `
        -Root $Context.BuildRoot `
        -Activity 'building the Windows Core candidate'
    [void][IO.Directory]::CreateDirectory($BuildRoot)

    $CargoPath = Get-OnzoaFullPath -Path $CargoPath
    [void](Assert-OnzoaRegularFile `
        -Path $CargoPath `
        -Description 'Cargo executable')
    $WorkspaceManifest = Join-Path $RepositoryRoot 'admin\trees\onzoa\core\_\Cargo.toml'
    [void](Assert-OnzoaRegularFile `
        -Path $WorkspaceManifest `
        -Description 'Rust workspace manifest' `
        -MaximumBytes 1048576)

    $LifecycleLock = Enter-OnzoaCandidateLifecycleLock `
        -Context $Context `
        -PlatformTargetId $Contracts[0].PlatformTargetId `
        -ExistingLock $CandidateLifecycleLock
    $BuildLock = $null
    try {
        $BuildLock = Enter-OnzoaFileLock `
            -Path (Join-Path $Context.LockRoot (
                "build-tools-$($Contracts[0].PlatformTargetId).lock"
            )) `
            -ControlledRoot $Context.DataRepo `
            -TimeoutSeconds 1800
        $CargoTargetRoot = $BuildRoot
        foreach ($Contract in $Contracts) {
            Assert-OnzoaCargoBuildPathBudget `
                -TargetRoot $CargoTargetRoot `
                -Contract $Contract `
                -CargoPath $CargoPath `
                -ManifestPath $WorkspaceManifest `
                -WorkingDirectory (Join-Path $RepositoryRoot 'admin\trees\onzoa\core\_')
        }
        $RustTargetConfiguration = Get-OnzoaCargoReleaseConfiguration -RepositoryRoot $RepositoryRoot `
            -PlatformTargetId $Contracts[0].PlatformTargetId `
            -EnvironmentVariables $EnvironmentVariables
        # One Cargo invocation per package keeps dependency features identical
        # between the complete bootstrap and a standalone _make.
        foreach ($Contract in $Contracts) {
            $Result = Invoke-OnzoaCapturedProcess `
                -Executable $CargoPath `
                -Arguments @(
                    '--config', $RustTargetConfiguration,
                    'build', '--locked', '--release',
                    '--package', $Contract.ProductPackage,
                    '--manifest-path', $WorkspaceManifest,
                    '--target', $Contract.PlatformTargetId,
                    '--target-dir', $CargoTargetRoot
                ) `
                -WorkingDirectory (Join-Path $RepositoryRoot 'admin\trees\onzoa\core\_') `
                -EnvironmentVariables $EnvironmentVariables `
                -UnsetEnvironmentVariables $UnsetEnvironmentVariables `
                -TimeoutSeconds 1800
            if ($Result.ExitCode -ne 0) {
                throw (
                    "Cargo build for $($Contract.ProductPackage) failed with exit code $($Result.ExitCode). " +
                    "$($Result.Error) $($Result.Output)"
                ).Trim()
            }
        }
        [void](Assert-OnzoaNativeTreePathBudget `
            -Root $CargoTargetRoot `
            -Description 'Core Cargo output path')

        $CandidateRoots = [Collections.Generic.List[string]]::new()
        foreach ($Contract in $Contracts) {
            $ArtifactPath = Join-Path $CargoTargetRoot (
                "$($Contract.PlatformTargetId)\release\" +
                $Contract.BuildBinary
            )
            [void](Assert-OnzoaRegularFile `
                -Path $ArtifactPath `
                -Description 'Built Windows Core artifact' `
                -MaximumBytes $Contract.MaximumBytes)
            $CandidateRoot = Publish-OnzoaBootstrapCandidate `
                -ArtifactPath $ArtifactPath `
                -Contract $Contract `
                -BuildRoot $BuildRoot `
                -ControlledRoot $Context.BuildRoot
            Write-Host "[BUILT] $ArtifactPath" -ForegroundColor Green
            $CandidateRoots.Add([string]$CandidateRoot)
        }
        Write-Output $CandidateRoots.ToArray()
    } finally {
        if ($null -ne $BuildLock) {
            $BuildLock.Dispose()
        }
        Exit-OnzoaCandidateLifecycleLock -LockHandle $LifecycleLock
    }
}
