[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-RootBuildTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Root build test failed: $Message"
    }
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = [IO.Path]::GetFullPath((Join-Path $WindowsRoot '..\..'))
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'builder\release\pointer.ps1')
. (Join-Path $WindowsRoot 'publication.ps1')

& (Join-Path $RepositoryRoot 'build.cmd')
Assert-RootBuildTest `
    -Condition ($LASTEXITCODE -eq 0) `
    -Message "build.cmd exited with $LASTEXITCODE"

$PlatformContract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $WindowsRoot 'contract.json')
$Contracts = @(Get-OnzoaWindowsProductContracts `
    -WindowsRoot $WindowsRoot `
    -PlatformTargetId $PlatformContract.PlatformTargetId)
$ReleasesRoot = Join-Path $RepositoryRoot 'data.repo\windows.release'
$Release = Read-OnzoaSelectedRelease `
    -ReleasesRoot $ReleasesRoot `
    -Contracts $Contracts
$ExpectedNames = @($Contracts | ForEach-Object { $_.ProductBinary })
$ActualNames = @($Release.Artifacts | ForEach-Object { $_.Name })
$BuiltInToolContracts = @(Read-OnzoaWindowsToolContracts `
    -Path (Join-Path $WindowsRoot 'tools\contract.json') `
    -PlatformTargetId $PlatformContract.PlatformTargetId)
$HostContract = Read-OnzoaWindowsHostContract `
    -Path (Join-Path $WindowsRoot 'host\contract.json') `
    -PlatformTargetId $PlatformContract.PlatformTargetId
$ToolContracts = @($BuiltInToolContracts; $HostContract)
$ToolManifestPaths = @($ToolContracts | ForEach-Object {
    Join-Path `
        (Join-Path $RepositoryRoot 'data\admin\tools') `
        ($_.ToolId.Replace('/', '\') + "\" + $_.PlatformTargetId +
            "\" + $_.ToolVersion + '\onzoa.tool.json')
})
$HostVersionPointer = Join-Path $RepositoryRoot (
    'data\admin\host\current.' + $PlatformContract.PlatformTargetId
)
$CandidateMembers = @(
    foreach ($Product in @('tools', 'host', 'user')) {
        $CandidatesRoot = Join-Path `
            $RepositoryRoot `
            "data.repo\windows.build\$Product\candidates"
        if ([IO.Directory]::Exists($CandidatesRoot)) {
            Get-ChildItem -LiteralPath $CandidatesRoot -Force
        }
    }
)
Assert-RootBuildTest `
    -Condition (
        $Release.Root.StartsWith(
            $ReleasesRoot + [IO.Path]::DirectorySeparatorChar,
            [StringComparison]::OrdinalIgnoreCase
        ) -and
        $Release.Artifacts.Count -eq $Contracts.Count -and
        [string]::Join('|', $ActualNames) -ceq
            [string]::Join('|', $ExpectedNames) -and
        @($Release.Artifacts | Where-Object {
            [IO.File]::Exists([string]$_.Path)
        }).Count -eq $Contracts.Count -and
        -not [IO.File]::Exists(
            (Join-Path $RepositoryRoot 'helloworld.exe')
        ) -and
        -not [IO.File]::Exists(
            (Join-Path $RepositoryRoot 'onzoa-dev.exe')
        ) -and
        -not [IO.File]::Exists(
            (Join-Path $RepositoryRoot 'onzoa-admin.exe')
        ) -and
        -not [IO.File]::Exists(
            (Join-Path $RepositoryRoot 'onzoa-host.exe')
        ) -and
        -not [IO.File]::Exists(
            (Join-Path $RepositoryRoot 'user.exe')
        ) -and
        [IO.Directory]::Exists(
            (Join-Path $RepositoryRoot 'data\admin\trees\core')
        ) -and
        [IO.File]::Exists(
            (Join-Path $RepositoryRoot 'data\admin.exe')
        ) -and
        [IO.File]::Exists($HostVersionPointer) -and
        [IO.File]::ReadAllText(
            $HostVersionPointer,
            [Text.Encoding]::UTF8
        ).TrimEnd("`r", "`n") -ceq $HostContract.ToolVersion -and
        @($ToolManifestPaths | Where-Object {
            [IO.File]::Exists($_)
        }).Count -eq $ToolContracts.Count -and
        -not [IO.File]::Exists(
            (Join-Path $RepositoryRoot 'data\admin\user.json')
        ) -and
        -not [IO.Directory]::Exists(
            (Join-Path $RepositoryRoot 'data\admin\runtime')
        ) -and
        $CandidateMembers.Count -eq 0
    ) `
    -Message 'build.cmd did not limit itself to one bundle publication'

Write-Host '[PASS] repository root build.cmd' -ForegroundColor Green
