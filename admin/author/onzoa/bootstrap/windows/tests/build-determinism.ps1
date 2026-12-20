[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-BuildDeterminismTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Build determinism test failed: $Message"
    }
}

function Invoke-BuildDeterminismPass {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)]$Plan
    )

    $ToolsCandidateRoots = @(
        Invoke-OnzoaWindowsToolsCandidateBuild `
            -Context $Context `
            -CargoPath $Plan.CargoPath `
            -EnvironmentVariables $Plan.EnvironmentVariables `
            -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables
    )
    $HostCandidateRoot = Invoke-OnzoaWindowsHostCandidateBuild `
        -Context $Context `
        -CargoPath $Plan.CargoPath `
        -EnvironmentVariables $Plan.EnvironmentVariables `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables |
        Select-Object -Last 1
    $UserCliCandidateRoot = Invoke-OnzoaWindowsUserCliCandidateBuild `
        -Context $Context `
        -CompilerPath $Plan.CompilerPath `
        -LinkerPath $Plan.LinkerPath `
        -EnvironmentVariables $Plan.EnvironmentVariables `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables |
        Select-Object -Last 1
    return Publish-OnzoaWindowsProducts `
        -Context $Context `
        -ToolsCandidateRoots ([string[]]$ToolsCandidateRoots) `
        -HostCandidateRoot ([string]$HostCandidateRoot) `
        -UserCliCandidateRoot ([string]$UserCliCandidateRoot)
}

function Get-BuildDeterminismSnapshot {
    param([Parameter(Mandatory = $true)]$Release)

    return @($Release.Artifacts |
        Sort-Object Name |
        ForEach-Object {
            [pscustomobject][ordered]@{
                Name = [string]$_.Name
                Length = [long]$_.Length
                Sha256 = [string]$_.Sha256
            }
        })
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = [IO.Path]::GetFullPath((Join-Path $WindowsRoot '..\..\..\..\..'))
. (Join-Path $WindowsRoot 'builder\context.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'builder\filesystem.ps1')
. (Join-Path $WindowsRoot 'publication.ps1')
. (Join-Path $WindowsRoot 'tools\candidate-build.ps1')
. (Join-Path $WindowsRoot 'host\candidate-build.ps1')
. (Join-Path $WindowsRoot 'user\candidate-build.ps1')
. (Join-Path $WindowsRoot 'toolchain\lifecycle.ps1')
. (Join-Path $WindowsRoot 'toolchain\environment.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')

$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
try {
    $SharedContext = New-OnzoaWindowsBootstrapContext `
        -DataRepo $DataRepo
    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $WindowsRoot 'contract.json')
    $ProductContracts = @(Get-OnzoaWindowsProductContracts `
        -WindowsRoot $WindowsRoot `
        -PlatformTargetId $PlatformContract.PlatformTargetId)
    $InstallRoot = Get-OnzoaToolchainTargetPath `
        -Context $SharedContext `
        -Contract $PlatformContract
    $Toolchain = Get-OnzoaValidToolchain `
        -Context $SharedContext `
        -Contract $PlatformContract `
        -InstallRoot $InstallRoot
    if ($null -eq $Toolchain) {
        throw 'Build determinism test requires the Contract toolchain.'
    }
    $Plan = Get-OnzoaToolchainEnvironment `
        -Context $SharedContext `
        -Contract $PlatformContract `
        -Toolchain $Toolchain
    $Context = New-OnzoaWindowsBootstrapContext -DataRepo $TestRoot

    $First = Invoke-BuildDeterminismPass `
        -Context $Context `
        -Plan $Plan
    $FirstSnapshot = @(Get-BuildDeterminismSnapshot -Release $First)
    $FirstCreated = (Get-Item -LiteralPath $First.Root).CreationTimeUtc
    $FirstReleasePointer = [IO.File]::ReadAllText(
        [string]$First.ReleasePointerPath,
        [Text.Encoding]::UTF8
    )

    Remove-OnzoaControlledPathWithRetry `
        -Path $Context.BuildRoot `
        -ControlledRoot $TestRoot `
        -Activity 'forcing a second clean Windows Bootstrap build'
    Start-Sleep -Milliseconds 1200

    $Second = Invoke-BuildDeterminismPass `
        -Context $Context `
        -Plan $Plan
    $SecondSnapshot = @(Get-BuildDeterminismSnapshot -Release $Second)
    $SecondCreated = (Get-Item -LiteralPath $Second.Root).CreationTimeUtc
    $SecondReleasePointer = [IO.File]::ReadAllText(
        [string]$Second.ReleasePointerPath,
        [Text.Encoding]::UTF8
    )

    Assert-BuildDeterminismTest `
        -Condition (
            $FirstSnapshot.Count -eq $ProductContracts.Count -and
            $SecondSnapshot.Count -eq $ProductContracts.Count
        ) `
        -Message 'a clean build did not produce every contracted artifact'
    $Differences = [Collections.Generic.List[string]]::new()
    for ($Index = 0; $Index -lt $FirstSnapshot.Count; $Index++) {
        $FirstArtifact = $FirstSnapshot[$Index]
        $SecondArtifact = $SecondSnapshot[$Index]
        if ($FirstArtifact.Name -cne $SecondArtifact.Name -or
            $FirstArtifact.Length -ne $SecondArtifact.Length -or
            $FirstArtifact.Sha256 -cne $SecondArtifact.Sha256) {
            $Differences.Add(
                "$($FirstArtifact.Name): $($FirstArtifact.Sha256) / " +
                $SecondArtifact.Sha256
            )
        }
    }
    Assert-BuildDeterminismTest `
        -Condition ($Differences.Count -eq 0) `
        -Message (
            'clean builds produced different artifacts: ' +
            [string]::Join('; ', $Differences)
        )

    $ReleaseDirectories = @(
        Get-ChildItem `
            -LiteralPath $Context.BootstrapReleaseRoot `
            -Directory `
            -Force
    )
    Assert-BuildDeterminismTest `
        -Condition (
            [string]$First.ReleaseId -ceq [string]$Second.ReleaseId -and
            [string]$First.Root -ceq [string]$Second.Root -and
            $ReleaseDirectories.Count -eq 1 -and
            $FirstCreated -eq $SecondCreated -and
            $FirstReleasePointer -ceq $SecondReleasePointer
        ) `
        -Message 'clean builds did not reuse one immutable Release and release pointer'
} finally {
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}

Write-Host '[PASS] Windows Bootstrap clean-build determinism' `
    -ForegroundColor Green
