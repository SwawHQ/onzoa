Set-StrictMode -Version 2.0

function Assert-OnzoaToolVersion {
    param([Parameter(Mandatory = $true)][string]$Version)

    if ($Version -cnotmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z') {
        throw "Tool Version must be exact MAJOR.MINOR.PATCH: $Version"
    }
    # Match the u64 components accepted by the Core skill version parser.
    [uint64]$Number = 0
    foreach ($Component in $Version.Split('.')) {
        if (-not [uint64]::TryParse($Component, [ref]$Number)) {
            throw "Tool version component exceeds UInt64: $Version"
        }
    }
    return $Version
}

function Read-OnzoaRustToolContract {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$ToolId,
        [Parameter(Mandatory = $true)][string]$Package,
        [Parameter(Mandatory = $true)][string]$Artifact,
        [Parameter(Mandatory = $true)][ValidateSet('host','tools')][string]$BuildGroup,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId
    )

    $Contract = Read-OnzoaJsonFile `
        -Path $Path `
        -Description 'Windows Rust tool build contract'
    Assert-OnzoaObjectFields `
        -Value $Contract `
        -Expected @(
            'schema', 'package', 'tool', 'version', 'staticCrt',
            'buildArtifact', 'artifact', 'maximumBytes'
        ) `
        -Description 'Windows Rust tool build contract'
    if ([string]$Contract.schema -cne 'onzoa.rust-tool-build/v1') {
        throw 'Unsupported Windows Rust tool build contract schema.'
    }
    if ($PlatformTargetId -cne 'x86_64-pc-windows-msvc') {
        throw 'Windows Rust tool v1 supports x86_64-pc-windows-msvc only.'
    }
    if ([string]$Contract.package -cne $Package -or
        [string]$Contract.tool -cne $ToolId -or
        $Contract.version -isnot [string] -or
        [string]$Contract.buildArtifact -cne "$Package.exe" -or
        [string]$Contract.artifact -cne $Artifact -or
        $Contract.staticCrt -isnot [bool] -or
        -not [bool]$Contract.staticCrt) {
        throw 'Windows Rust tool build identity is invalid.'
    }
    $MaximumBytes = [long]$Contract.maximumBytes
    if ($MaximumBytes -le 0 -or $MaximumBytes -gt 64MB) {
        throw 'Windows Rust tool maximumBytes is invalid.'
    }
    return [pscustomobject][ordered]@{
        Schema = [string]$Contract.schema
        Revision = Get-OnzoaFileSha256 -Path $Path
        PlatformTargetId = $PlatformTargetId
        ProductPackage = [string]$Contract.package
        ToolId = [string]$Contract.tool
        ToolVersion = Assert-OnzoaToolVersion -Version $Contract.version
        BuildGroup = $BuildGroup
        BuildBinary = [string]$Contract.buildArtifact
        ProductBinary = [string]$Contract.artifact
        StaticCrt = [bool]$Contract.staticCrt
        MaximumBytes = $MaximumBytes
    }
}

function Invoke-OnzoaRustCandidateBuild {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)]$Contract,
        [Parameter(Mandatory = $true)]$Plan,
        [IO.FileStream]$CandidateLifecycleLock = $null
    )

    $RepositoryRoot = Assert-OnzoaRepositoryRootPathBudget `
        -RepositoryRoot (& (Join-Path $PSScriptRoot '..\..\root.ps1'))
    $BuildRoot = Assert-OnzoaPathInsideRoot `
        -Path (Join-Path $Context.BuildRoot $Contract.BuildGroup) `
        -Root $Context.BuildRoot `
        -Activity 'building the Windows Rust tool candidate'
    [void][IO.Directory]::CreateDirectory($BuildRoot)
    $CargoPath = Get-OnzoaFullPath -Path $Plan.CargoPath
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
                "build-$($Contract.BuildGroup)-$($Contract.PlatformTargetId).lock"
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
            -EnvironmentVariables $Plan.EnvironmentVariables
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
            -EnvironmentVariables $Plan.EnvironmentVariables `
            -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables `
            -TimeoutSeconds 1800
        if ($Result.ExitCode -ne 0) {
            throw (
                'Cargo build failed with exit code ' +
                "$($Result.ExitCode). $($Result.Error) $($Result.Output)"
            ).Trim()
        }
        [void](Assert-OnzoaNativeTreePathBudget `
            -Root $BuildRoot `
            -Description 'Rust Cargo output path')
        $ArtifactPath = Join-Path $BuildRoot (
            "$($Contract.PlatformTargetId)\release\$($Contract.BuildBinary)"
        )
        $Artifact = Assert-OnzoaRegularFile `
            -Path $ArtifactPath `
            -Description 'Built Windows Rust tool artifact' `
            -MaximumBytes $Contract.MaximumBytes
        if ([long]$Artifact.Length -le 0) {
            throw 'Built Windows Rust tool artifact is empty.'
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
