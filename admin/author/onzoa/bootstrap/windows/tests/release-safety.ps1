[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-ReleaseSafetyTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Release safety test failed: $Message"
    }
}

function New-ReleaseSafetyFixture {
    param(
        [string]$Name,
        [string]$Content,
        [string]$Root,
        [string]$PlatformTargetId
    )

    $Path = Join-Path $Root $Name
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
    $Item = Get-Item -LiteralPath $Path
    return [pscustomobject][ordered]@{
        Contract = [pscustomobject][ordered]@{
            PlatformTargetId = $PlatformTargetId
            ProductBinary = $Name
            MaximumBytes = 1MB
        }
        Candidate = [pscustomobject][ordered]@{
            PlatformTargetId = $PlatformTargetId
            Name = $Name
            ArtifactPath = $Path
            Length = [long]$Item.Length
            Sha256 = Get-OnzoaFileSha256 -Path $Path
        }
    }
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = [IO.Path]::GetFullPath((Join-Path $WindowsRoot '..\..\..\..\..'))
. (Join-Path $WindowsRoot 'builder\context.ps1')
. (Join-Path $WindowsRoot 'builder\release\publication.ps1')

. (Join-Path $PSScriptRoot 'paths.ps1')
$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
try {
    $Context = New-OnzoaWindowsBootstrapContext -DataRepo $TestRoot
    $FixtureRoot = Join-Path $Context.BuildRoot 'fixtures'
    [void][IO.Directory]::CreateDirectory($FixtureRoot)
    $PlatformTargetId = 'x86_64-pc-windows-msvc'
    $Fixtures = @(
        New-ReleaseSafetyFixture `
            -Name 'core.exe' -Content 'core-a' `
            -Root $FixtureRoot -PlatformTargetId $PlatformTargetId
        New-ReleaseSafetyFixture `
            -Name 'user.exe' -Content 'user-a' `
            -Root $FixtureRoot -PlatformTargetId $PlatformTargetId
        New-ReleaseSafetyFixture `
            -Name 'host.exe' -Content 'host-a' `
            -Root $FixtureRoot -PlatformTargetId $PlatformTargetId
    )
    $Contracts = @($Fixtures | ForEach-Object { $_.Contract })
    $Candidates = @($Fixtures | ForEach-Object { $_.Candidate })

    $First = Publish-OnzoaBootstrapRelease `
        -Context $Context `
        -Contracts $Contracts `
        -Candidates $Candidates
    $FirstCreated = (Get-Item -LiteralPath $First.Root).CreationTimeUtc
    $Second = Publish-OnzoaBootstrapRelease `
        -Context $Context `
        -Contracts $Contracts `
        -Candidates $Candidates
    Assert-ReleaseSafetyTest `
        -Condition (
            $First.ReleaseId -ceq $Second.ReleaseId -and
            (Get-Item -LiteralPath $Second.Root).CreationTimeUtc -eq
                $FirstCreated -and
            $Second.Artifacts.Count -eq 3
        ) `
        -Message 'identical content did not reuse one complete Release'

    $PreviousReleasePointer = [IO.File]::ReadAllText($First.ReleasePointerPath)
    $InvalidCandidates = @($Candidates)
    $InvalidCandidates[2] = [pscustomobject][ordered]@{
        PlatformTargetId = $PlatformTargetId
        Name = 'host.exe'
        ArtifactPath = Join-Path $FixtureRoot 'missing.exe'
        Length = 1
        Sha256 = '0' * 64
    }
    $Rejected = $false
    try {
        [void](Publish-OnzoaBootstrapRelease `
            -Context $Context `
            -Contracts $Contracts `
            -Candidates $InvalidCandidates)
    } catch {
        $Rejected = $true
    }
    Assert-ReleaseSafetyTest `
        -Condition (
            $Rejected -and
            [IO.File]::ReadAllText($First.ReleasePointerPath) -ceq $PreviousReleasePointer
        ) `
        -Message 'incomplete input changed the selected Release'

    # A numeric string or fractional length can cast to the correct byte
    # count in PowerShell. Neither is a valid JSON integer in the manifest.
    $OriginalManifest = [IO.File]::ReadAllBytes($First.ManifestPath)
    try {
        $Document = Read-OnzoaJsonFile `
            -Path $First.ManifestPath -Description 'test release manifest'
        $Size = $Candidates[0].Length
        foreach ($InvalidLength in @([string]$Size, ($Size + 0.25))) {
            $Document.artifacts[0].length = $InvalidLength
            [IO.File]::WriteAllText(
                $First.ManifestPath,
                (ConvertTo-OnzoaJsonText -Value $Document),
                [Text.UTF8Encoding]::new($false)
            )
            $Rejected = $false
            try {
                [void](Read-OnzoaSelectedRelease `
                    -ReleasesRoot $Context.BootstrapReleaseRoot `
                    -Contracts $Contracts)
            } catch {
                $Rejected = $_.Exception.Message -like 'Release artifact validation failed:*'
            }
            Assert-ReleaseSafetyTest `
                -Condition $Rejected `
                -Message "accepted a non-integer artifact length: $InvalidLength"
        }
    } finally {
        [IO.File]::WriteAllBytes($First.ManifestPath, $OriginalManifest)
    }

    $UnexpectedPath = Join-Path $First.Root 'unexpected.bin'
    [IO.File]::WriteAllText($UnexpectedPath, 'unexpected')
    $Rejected = $false
    try {
        [void](Read-OnzoaSelectedRelease `
            -ReleasesRoot $Context.BootstrapReleaseRoot `
            -Contracts $Contracts)
    } catch {
        $Rejected = $true
    }
    Assert-ReleaseSafetyTest `
        -Condition $Rejected `
        -Message 'a Release with unexpected membership was accepted'
    [IO.File]::Delete($UnexpectedPath)

    $OtherPlatformTargetId = 'aarch64-pc-windows-msvc'
    $InterruptedRoot = Join-Path $Context.BootstrapReleaseRoot (
        ".publish-$PlatformTargetId-11111111111111111111111111111111.tmp"
    )
    $OtherInterruptedRoot = Join-Path $Context.BootstrapReleaseRoot (
        ".publish-$OtherPlatformTargetId-22222222222222222222222222222222.tmp"
    )
    foreach ($Path in @($InterruptedRoot, $OtherInterruptedRoot)) {
        [void][IO.Directory]::CreateDirectory($Path)
        [IO.File]::WriteAllText((Join-Path $Path 'partial'), 'partial')
    }
    [void](Publish-OnzoaBootstrapRelease `
        -Context $Context `
        -Contracts $Contracts `
        -Candidates $Candidates)
    Assert-ReleaseSafetyTest `
        -Condition (
            -not [IO.Directory]::Exists($InterruptedRoot) -and
            [IO.Directory]::Exists($OtherInterruptedRoot)
        ) `
        -Message 'publication cleanup crossed a platform target boundary'

    $OtherFixtureRoot = Join-Path $FixtureRoot $OtherPlatformTargetId
    [void][IO.Directory]::CreateDirectory($OtherFixtureRoot)
    $OtherFixtures = @(
        New-ReleaseSafetyFixture `
            -Name 'core.exe' -Content 'core-b' `
            -Root $OtherFixtureRoot `
            -PlatformTargetId $OtherPlatformTargetId
        New-ReleaseSafetyFixture `
            -Name 'user.exe' -Content 'user-b' `
            -Root $OtherFixtureRoot `
            -PlatformTargetId $OtherPlatformTargetId
        New-ReleaseSafetyFixture `
            -Name 'host.exe' -Content 'host-b' `
            -Root $OtherFixtureRoot `
            -PlatformTargetId $OtherPlatformTargetId
    )
    $OtherContracts = @($OtherFixtures | ForEach-Object { $_.Contract })
    $OtherCandidates = @($OtherFixtures | ForEach-Object { $_.Candidate })
    $OtherRelease = Publish-OnzoaBootstrapRelease `
        -Context $Context `
        -Contracts $OtherContracts `
        -Candidates $OtherCandidates
    Assert-ReleaseSafetyTest `
        -Condition (
            -not [IO.Directory]::Exists($OtherInterruptedRoot) -and
            [IO.File]::ReadAllText($First.ReleasePointerPath).Trim() -ceq
                $First.ReleaseId -and
            [IO.File]::ReadAllText($OtherRelease.ReleasePointerPath).Trim() -ceq
                $OtherRelease.ReleaseId
        ) `
        -Message 'platform-target publication cleanup or selection was not isolated'

    # Keep a good release selected while retrying a different, damaged ReleaseId.
    $NextRoot = Join-Path $FixtureRoot 'next'
    [void][IO.Directory]::CreateDirectory($NextRoot)
    $NewCandidate = New-ReleaseSafetyFixture `
        -Name 'user.exe' -Content 'user-b' `
        -Root $NextRoot -PlatformTargetId $PlatformTargetId
    $NextCandidates = @($Candidates[0], $NewCandidate.Candidate, $Candidates[2])
    $Next = Publish-OnzoaBootstrapRelease `
        -Context $Context -Contracts $Contracts -Candidates $NextCandidates
    $Damaged = Join-Path $First.Root 'user.exe'
    [IO.File]::WriteAllText($Damaged, 'user-x')
    $Rejected = $false
    try {
        [void](Publish-OnzoaBootstrapRelease `
            -Context $Context -Contracts $Contracts -Candidates $Candidates)
    } catch {
        $Rejected = $_.Exception.Message -like 'Release artifact validation failed:*'
    }
    Assert-ReleaseSafetyTest `
        -Condition (
            $Rejected -and
            [IO.File]::ReadAllText($Damaged) -ceq 'user-x' -and
            [IO.File]::ReadAllText($First.ReleasePointerPath).Trim() -ceq $Next.ReleaseId
        ) `
        -Message 'retry changed a damaged immutable release or the selected release'

    # A directory occupying a pointer path may contain unrelated files.
    $Pointer = $Next.ReleasePointerPath
    [IO.File]::Delete($Pointer)
    [void][IO.Directory]::CreateDirectory($Pointer)
    $Marker = Join-Path $Pointer 'keep.txt'
    [IO.File]::WriteAllText($Marker, 'keep')
    $Rejected = $false
    try {
        [void](Publish-OnzoaBootstrapRelease `
            -Context $Context -Contracts $Contracts -Candidates $NextCandidates)
    } catch {
        $Rejected = $_.Exception.Message -like 'Unsafe Bootstrap Release pointer:*'
    }
    Assert-ReleaseSafetyTest `
        -Condition ($Rejected -and [IO.File]::ReadAllText($Marker) -ceq 'keep') `
        -Message 'publication replaced or removed a non-file pointer destination'
} finally {
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}

Write-Host '[PASS] Windows Bootstrap Release safety' -ForegroundColor Green
