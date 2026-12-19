[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-BootstrapReleaseTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Bootstrap Release test failed: $Message"
    }
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = [IO.Path]::GetFullPath((Join-Path $WindowsRoot '..\..'))
. (Join-Path $WindowsRoot 'builder\context.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'builder\release\pointer.ps1')
. (Join-Path $WindowsRoot 'publication.ps1')
. (Join-Path $WindowsRoot 'tools\candidate-build.ps1')
. (Join-Path $WindowsRoot 'tool-publication.ps1')
. (Join-Path $WindowsRoot 'host\candidate-build.ps1')
. (Join-Path $WindowsRoot 'user\candidate-build.ps1')
. (Join-Path $WindowsRoot 'toolchain\lifecycle.ps1')
. (Join-Path $WindowsRoot 'toolchain\environment.ps1')
. (Join-Path $PSScriptRoot 'pe-imports.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')

$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
$ToolFixtureRoot = Join-Path `
    (Join-Path $DataRepo 'windows.test') `
    ("mh" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$ToolCaseFixtureRoot = Join-Path `
    (Join-Path $DataRepo 'windows.test') `
    ("mc" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    $SharedContext = New-OnzoaWindowsBootstrapContext -DataRepo $DataRepo
    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $WindowsRoot 'contract.json')
    $Contracts = @(Get-OnzoaWindowsProductContracts `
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
        throw 'Bootstrap Release test requires the Contract toolchain.'
    }
    $Plan = Get-OnzoaToolchainEnvironment `
        -Context $SharedContext `
        -Contract $PlatformContract `
        -Toolchain $Toolchain

    $Context = New-OnzoaWindowsBootstrapContext -DataRepo $TestRoot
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
    $CandidateRoots = @(
        [string[]]$ToolsCandidateRoots
        [string]$HostCandidateRoot
        [string]$UserCliCandidateRoot
    )
    for ($Index = 0; $Index -lt $Contracts.Count; $Index++) {
        $Members = @(Get-ChildItem `
            -LiteralPath $CandidateRoots[$Index] `
            -Force)
        Assert-BootstrapReleaseTest `
            -Condition (
                $Members.Count -eq 1 -and
                -not $Members[0].PSIsContainer -and
                [string]$Members[0].Name -ceq
                    [string]$Contracts[$Index].ProductBinary
            ) `
            -Message 'Candidate does not contain exactly one product binary'
    }

    $Arguments = @{
        Context = $Context
        ToolsCandidateRoots = [string[]]$ToolsCandidateRoots
        HostCandidateRoot = [string]$HostCandidateRoot
        UserCliCandidateRoot = [string]$UserCliCandidateRoot
    }
    $First = Publish-OnzoaWindowsProducts @Arguments
    $FirstCreated = (Get-Item -LiteralPath $First.Root).CreationTimeUtc
    $Second = Publish-OnzoaWindowsProducts @Arguments
    $Selected = Read-OnzoaSelectedRelease `
        -ReleasesRoot $Context.BootstrapReleaseRoot `
        -Contracts $Contracts

    $ReleaseDirectories = @(
        Get-ChildItem -LiteralPath $Context.BootstrapReleaseRoot `
            -Directory -Force
    )
    $ExpectedNames = @($Contracts | ForEach-Object { $_.ProductBinary })
    $ActualNames = @($Selected.Artifacts | ForEach-Object { $_.Name })
    Assert-BootstrapReleaseTest `
        -Condition (
            [string]$First.ReleaseId -ceq [string]$Second.ReleaseId -and
            [string]$Selected.ReleaseId -ceq [string]$First.ReleaseId -and
            $ReleaseDirectories.Count -eq 1 -and
            (Get-Item -LiteralPath $Second.Root).CreationTimeUtc -eq
                $FirstCreated -and
            $Selected.Artifacts.Count -eq $Contracts.Count -and
            [string]::Join('|', $ActualNames) -ceq
                [string]::Join('|', $ExpectedNames)
        ) `
        -Message 'bundle publication is not complete, immutable, and idempotent'
    $ReleasePointer = [IO.File]::ReadAllText(
        [string]$First.ReleasePointerPath,
        [Text.Encoding]::UTF8
    ).Trim()
    Assert-BootstrapReleaseTest `
        -Condition ($ReleasePointer -ceq [string]$First.ReleaseId) `
        -Message 'the target release pointer does not select the bundle Release'

    foreach ($Artifact in $Selected.Artifacts) {
        [void](Assert-OnzoaNoExternalCrtImports `
            -ArtifactPath $Artifact.Path `
            -LinkerPath $Plan.LinkerPath `
            -EnvironmentVariables $Plan.EnvironmentVariables `
            -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables)
    }
    $CoreArtifact = @($Selected.Artifacts | Where-Object {
        $_.Name -ceq 'helloworld.exe'
    })[0]
    $Output = & $CoreArtifact.Path 'Bootstrap'
    Assert-BootstrapReleaseTest `
        -Condition (
            $LASTEXITCODE -eq 0 -and
            [string]$Output -ceq 'Hello, Bootstrap!'
        ) `
        -Message 'the bundled Helloworld tool did not run correctly'
    $DevArtifact = @($Selected.Artifacts | Where-Object {
        $_.Name -ceq 'onzoa-dev.exe'
    })[0]
    $DevUserHome = Join-Path $TestRoot 'dev-user-home'
    [void][IO.Directory]::CreateDirectory($DevUserHome)
    $DevResult = Invoke-OnzoaCapturedProcess `
        -Executable $DevArtifact.Path `
        -Arguments @('dev/bun/mode', 'managed') `
        -WorkingDirectory $Selected.Root `
        -EnvironmentVariables @{
            ONZOA_USER_HOME = $DevUserHome
        }
    $DevDocument = Join-Path `
        $DevUserHome `
        'export\dev\bun\mode\mode.json'
    Assert-BootstrapReleaseTest `
        -Condition (
            $DevResult.ExitCode -eq 0 -and
            $DevResult.Output -ceq 'managed' -and
            [IO.File]::Exists($DevDocument) -and
            [IO.File]::ReadAllText($DevDocument).Contains(
                '"mode": "managed"'
            )
        ) `
        -Message 'the bundled Dev executable did not persist Bun mode'

    $ToolCaseAdminRoot = Join-Path $ToolCaseFixtureRoot 'data\admin'
    [void][IO.Directory]::CreateDirectory(
        (Join-Path $ToolCaseAdminRoot 'tools\Onzoa')
    )
    $ToolCaseContext = New-OnzoaWindowsBootstrapContext `
        -DataRepo (Join-Path $ToolCaseFixtureRoot 'data.repo')
    $NoncanonicalToolParentRejected = $false
    try {
        [void](Publish-OnzoaWindowsBootstrapTools `
            -Context $ToolCaseContext `
            -BootstrapRelease $First)
    } catch {
        $NoncanonicalToolParentRejected =
            $_.Exception.Message.Contains('non-canonical name')
    }
    Assert-BootstrapReleaseTest `
        -Condition $NoncanonicalToolParentRejected `
        -Message 'Tool publication accepted a non-canonical ToolId directory'

    $ToolAdminRoot = Join-Path $ToolFixtureRoot 'data\admin'
    [void][IO.Directory]::CreateDirectory($ToolAdminRoot)
    $ToolContext = New-OnzoaWindowsBootstrapContext `
        -DataRepo (Join-Path $ToolFixtureRoot 'data.repo')
    $FirstTools = @(Publish-OnzoaWindowsBootstrapTools `
        -Context $ToolContext `
        -BootstrapRelease $First)
    $FirstToolCreated = @($FirstTools | ForEach-Object {
        (Get-Item -LiteralPath $_.Root).CreationTimeUtc
    })
    $SecondTools = @(Publish-OnzoaWindowsBootstrapTools `
        -Context $ToolContext `
        -BootstrapRelease $First)
    $BuiltInToolContracts = @(Read-OnzoaWindowsToolContracts `
        -Path (Join-Path $WindowsRoot 'tools\contract.json') `
        -PlatformTargetId $PlatformContract.PlatformTargetId)
    $ToolContracts = @(
        $BuiltInToolContracts
        Read-OnzoaWindowsHostContract `
            -Path (Join-Path $WindowsRoot 'host\contract.json') `
            -PlatformTargetId $PlatformContract.PlatformTargetId
    )
    $ExpectedToolRoots = @($ToolContracts | ForEach-Object {
        Join-Path `
            $ToolAdminRoot `
            ("tools\" + $_.ToolId.Replace('/', '\') + "\" +
                $_.PlatformTargetId + "\" + $_.ToolVersion)
    })
    Assert-BootstrapReleaseTest `
        -Condition (
            $FirstTools.Count -eq $ToolContracts.Count -and
            $SecondTools.Count -eq $ToolContracts.Count -and
            @($ExpectedToolRoots | Where-Object {
                [IO.File]::Exists((Join-Path `
                    $_ `
                    'onzoa.tool.json'))
            }).Count -eq $ToolContracts.Count -and
            @($SecondTools | ForEach-Object {
                (Get-Item -LiteralPath $_.Root).CreationTimeUtc
            } | Where-Object {
                $FirstToolCreated -cnotcontains $_
            }).Count -eq 0 -and
            -not [IO.File]::Exists((Join-Path `
                $ToolAdminRoot `
                'user.json')) -and
            -not [IO.Directory]::Exists((Join-Path `
                $ToolAdminRoot `
                'runtime'))
        ) `
        -Message 'Bootstrap tools were not published directly and idempotently'

    $InvalidLengthTool = $SecondTools[0]
    $InvalidLengthManifestPath = [string]$InvalidLengthTool.ManifestPath
    [byte[]]$OriginalManifestBytes =
        [IO.File]::ReadAllBytes($InvalidLengthManifestPath)
    foreach ($InvalidLength in @('123', [double]123.5)) {
        try {
            $InvalidLengthManifest = Read-OnzoaJsonFile `
                -Path $InvalidLengthManifestPath `
                -Description 'Tool Release manifest test fixture'
            $InvalidLengthManifest.executable.length = $InvalidLength
            [IO.File]::WriteAllText(
                $InvalidLengthManifestPath,
                (ConvertTo-OnzoaJsonText -Value $InvalidLengthManifest),
                [Text.UTF8Encoding]::new($false)
            )
            $InvalidLengthRejected = $false
            try {
                [void](Publish-OnzoaWindowsBootstrapTools `
                    -Context $ToolContext `
                    -BootstrapRelease $First)
            } catch {
                $InvalidLengthRejected = $_.Exception.Message.Contains(
                    'length must be a JSON integer'
                )
            }
            Assert-BootstrapReleaseTest `
                -Condition $InvalidLengthRejected `
                -Message 'Tool publication accepted a non-integer manifest length'
        } finally {
            [IO.File]::WriteAllBytes(
                $InvalidLengthManifestPath,
                $OriginalManifestBytes
            )
        }
    }

    $InstalledDev = @($SecondTools | Where-Object {
        $_.ToolId -ceq 'onzoa/core/dev'
    })[0]
    $InstalledDevUserHome = Join-Path $ToolFixtureRoot 'data\dev'
    [void][IO.Directory]::CreateDirectory($InstalledDevUserHome)
    $InstalledDevResult = Invoke-OnzoaCapturedProcess `
        -Executable $InstalledDev.ExecutablePath `
        -Arguments @('dev/bun/mode', 'disabled') `
        -WorkingDirectory $InstalledDev.Root `
        -EnvironmentVariables @{
            ONZOA_USER_HOME = $InstalledDevUserHome
        }
    Assert-BootstrapReleaseTest `
        -Condition (
            $InstalledDevResult.ExitCode -eq 0 -and
            $InstalledDevResult.Output -ceq 'disabled'
        ) `
        -Message 'installed Tool Release did not run independently'

    $TamperedTool = $SecondTools[0]
    $TamperedBytes = [IO.File]::ReadAllBytes($TamperedTool.ExecutablePath)
    $TamperedBytes[0] = $TamperedBytes[0] -bxor 0xff
    [IO.File]::WriteAllBytes($TamperedTool.ExecutablePath, $TamperedBytes)
    $TamperedToolRejected = $false
    try {
        [void](Publish-OnzoaWindowsBootstrapTools `
            -Context $ToolContext `
            -BootstrapRelease $First)
    } catch {
        $TamperedToolRejected = $true
    }
    Assert-BootstrapReleaseTest `
        -Condition $TamperedToolRejected `
        -Message 'Tool publication overwrote or accepted a changed exact version'

    $ToolsCandidateArtifact = Join-Path `
        $ToolsCandidateRoots[0] `
        $Contracts[0].ProductBinary
    $CandidateBytes = [IO.File]::ReadAllBytes($ToolsCandidateArtifact)
    $CandidateBytes[0] = $CandidateBytes[0] -bxor 0xff
    [IO.File]::WriteAllBytes($ToolsCandidateArtifact, $CandidateBytes)
    $Rejected = $false
    try {
        [void](Publish-OnzoaWindowsProducts @Arguments)
    } catch {
        $Rejected = $true
    }
    Assert-BootstrapReleaseTest `
        -Condition $Rejected `
        -Message 'bundle publication accepted a tampered Candidate'
    $ReleasePointerAfterFailure = [IO.File]::ReadAllText(
        [string]$First.ReleasePointerPath,
        [Text.Encoding]::UTF8
    ).Trim()
    Assert-BootstrapReleaseTest `
        -Condition ($ReleasePointerAfterFailure -ceq [string]$First.ReleaseId) `
        -Message 'failed bundle publication changed the release pointer'

    $UserCliContractIndex = $ToolsCandidateRoots.Count + 1
    $LockedCandidateArtifact = Join-Path `
        $UserCliCandidateRoot `
        $Contracts[$UserCliContractIndex].ProductBinary
    $LockedCandidateStream = [IO.File]::Open(
        $LockedCandidateArtifact,
        [IO.FileMode]::Open,
        [IO.FileAccess]::Read,
        [IO.FileShare]::None
    )
    try {
        $CleanupRecords = @(
            Clear-OnzoaWindowsProductCandidates -Context $Context 3>&1
        )
    } finally {
        $LockedCandidateStream.Dispose()
    }
    $CleanupWarnings = @($CleanupRecords | Where-Object {
        $_ -is [Management.Automation.WarningRecord]
    })
    Assert-BootstrapReleaseTest `
        -Condition (
            $CleanupWarnings.Count -ge 1 -and
            [IO.Directory]::Exists([string]$UserCliCandidateRoot)
        ) `
        -Message 'Candidate cleanup failure was not reported as a warning'

    Clear-OnzoaWindowsProductCandidates -Context $Context
    $RemainingCandidateRoots = @($CandidateRoots | Where-Object {
        Test-OnzoaPathExists -Path $_
    })
    Assert-BootstrapReleaseTest `
        -Condition ($RemainingCandidateRoots.Count -eq 0) `
        -Message 'a later Candidate cleanup did not remove stale members'
} finally {
    if ([IO.Directory]::Exists($ToolCaseFixtureRoot)) {
        [IO.Directory]::Delete($ToolCaseFixtureRoot, $true)
    }
    if ([IO.Directory]::Exists($ToolFixtureRoot)) {
        [IO.Directory]::Delete($ToolFixtureRoot, $true)
    }
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}

Write-Host '[PASS] Windows Bootstrap bundle Release' -ForegroundColor Green
