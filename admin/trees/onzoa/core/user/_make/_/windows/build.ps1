[CmdletBinding(DefaultParameterSetName = 'Build')]
param(
    [Parameter(Mandatory = $true)][string]$PlatformTargetId,
    [Parameter(Mandatory = $true, ParameterSetName = 'Read')][switch]$ContractOnly,
    [Parameter(Mandatory = $true, ParameterSetName = 'Build')][hashtable]$Build
)

$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'contract.ps1')
$Contract = Read-OnzoaWindowsUserCliContract -Path (Join-Path $PSScriptRoot 'contract.json') `
    -PlatformTargetId $PlatformTargetId
if ($ContractOnly) { return $Contract }

$Context = $Build.Context
$Plan = $Build.Plan
$SourceRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\_'))
$BuildRoot = Join-Path $Context.BuildRoot 'user'
$BuildRoot = Assert-OnzoaPathInsideRoot `
    -Path $BuildRoot `
    -Root $Context.BuildRoot `
    -Activity 'building the Windows User CLI candidate'
[void][IO.Directory]::CreateDirectory($BuildRoot)

$CompilerPath = Get-OnzoaFullPath -Path $Plan.CompilerPath
$LinkerPath = Get-OnzoaFullPath -Path $Plan.LinkerPath
[void](Assert-OnzoaRegularFile `
    -Path $CompilerPath `
    -Description 'C compiler executable')
[void](Assert-OnzoaRegularFile `
    -Path $LinkerPath `
    -Description 'linker executable')

$LifecycleLock = Enter-OnzoaCandidateLifecycleLock `
    -Context $Context `
    -PlatformTargetId $Contract.PlatformTargetId `
    -ExistingLock $Build.CandidateLifecycleLock
$Lock = $null
try {
    $Lock = Enter-OnzoaFileLock `
        -Path (Join-Path $Context.LockRoot (
            "build-user-$($Contract.PlatformTargetId).lock"
        )) `
        -ControlledRoot $Context.DataRepo `
        -TimeoutSeconds 1800
    $OutputRoot = $BuildRoot
    [void][IO.Directory]::CreateDirectory($OutputRoot)
    $ObjectPaths = @($Contract.Sources | ForEach-Object {
        Join-Path $OutputRoot ([IO.Path]::ChangeExtension($_, '.obj'))
    })
    $ArtifactPath = Join-Path $OutputRoot $Contract.BuildBinary
    foreach ($OutputPath in @($ObjectPaths + $ArtifactPath)) {
        if (Test-OnzoaPathExists -Path $OutputPath) {
            Remove-OnzoaControlledPathWithRetry `
                -Path $OutputPath `
                -ControlledRoot $Context.BuildRoot `
                -Activity 'replacing a User CLI build output'
        }
    }

    $SourcePaths = @($Contract.Sources | ForEach-Object {
        $SourcePath = Resolve-OnzoaChildPath `
            -Root $SourceRoot `
            -RelativePath $_ `
            -Description 'Windows User CLI source'
        [void](Assert-OnzoaRegularFile `
            -Path $SourcePath `
            -Description 'Windows User CLI source' `
            -MaximumBytes 1MB)
        $SourcePath
    })
    [void](Assert-OnzoaRegularFile `
        -Path (Join-Path $SourceRoot 'user.h') `
        -Description 'Windows User CLI header' `
        -MaximumBytes 1MB)
    [string[]]$NativePaths = @($CompilerPath, $LinkerPath) +
        $SourcePaths + $ObjectPaths + @($ArtifactPath, $OutputRoot)
    [void](Assert-OnzoaNativePathBudget `
        -Paths $NativePaths `
        -Description 'planned User CLI native build path')
    for ($Index = 0; $Index -lt $SourcePaths.Count; $Index++) {
        $CompileResult = Invoke-OnzoaCapturedProcess `
            -Executable $CompilerPath `
            -Arguments @(
                $Contract.CompilerArguments
                "/Fo$($ObjectPaths[$Index])"
                $SourcePaths[$Index]
            ) `
            -WorkingDirectory $SourceRoot `
            -EnvironmentVariables $Plan.EnvironmentVariables `
            -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables `
            -TimeoutSeconds 300
        if ($CompileResult.ExitCode -ne 0) {
            throw (
                'User CLI compilation failed with exit code ' +
                "$($CompileResult.ExitCode). $($CompileResult.Error) " +
                "$($CompileResult.Output)"
            ).Trim()
        }
        [void](Assert-OnzoaRegularFile `
            -Path $ObjectPaths[$Index] `
            -Description 'Windows User CLI object')
    }

    $LinkResult = Invoke-OnzoaCapturedProcess `
        -Executable $LinkerPath `
        -Arguments @(
            $Contract.LinkerArguments
            "/out:$ArtifactPath"
            $ObjectPaths
            $Contract.Libraries
        ) `
        -WorkingDirectory $OutputRoot `
        -EnvironmentVariables $Plan.EnvironmentVariables `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables `
        -TimeoutSeconds 300
    if ($LinkResult.ExitCode -ne 0) {
        throw (
            "User CLI link failed with exit code " +
            "$($LinkResult.ExitCode). $($LinkResult.Error) " +
            "$($LinkResult.Output)"
        ).Trim()
    }
    [void](Assert-OnzoaNativeTreePathBudget `
        -Root $OutputRoot `
        -Description 'User CLI native output path')
    $Artifact = Assert-OnzoaRegularFile `
        -Path $ArtifactPath `
        -Description 'Built Windows User CLI' `
        -MaximumBytes $Contract.MaximumBytes
    if ([long]$Artifact.Length -le 0) {
        throw 'Built Windows User CLI is empty.'
    }
    $CandidateRoot = Publish-OnzoaBootstrapCandidate `
        -ArtifactPath $ArtifactPath `
        -Contract $Contract `
        -BuildRoot $BuildRoot `
        -ControlledRoot $Context.BuildRoot
    Write-Host "[BUILT] $ArtifactPath" -ForegroundColor Green
    Write-Output $CandidateRoot
} finally {
    if ($null -ne $Lock) {
        $Lock.Dispose()
    }
    Exit-OnzoaCandidateLifecycleLock -LockHandle $LifecycleLock
}
