[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-MainTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Main test failed: $Message"
    }
}

$WindowsRoot = Split-Path -Path $PSScriptRoot -Parent
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'tools\contract.ps1')
. (Join-Path $WindowsRoot 'host\contract.ps1')
if ([string]::IsNullOrWhiteSpace($DataRepo)) {
    $DataRepo = [IO.Path]::GetFullPath((
        Join-Path $WindowsRoot '..\..\data.repo'
    ))
}
$FirstResults = @(& (Join-Path $WindowsRoot 'main.ps1'))
Assert-MainTest `
    -Condition ($FirstResults.Count -eq 1) `
    -Message 'first invocation did not return exactly one Bootstrap Release'
$First = $FirstResults[0]
$PlatformContract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $WindowsRoot 'contract.json')
$BuiltInToolContracts = @(Read-OnzoaWindowsToolContracts `
    -Path (Join-Path $WindowsRoot 'tools\contract.json') `
    -PlatformTargetId $PlatformContract.PlatformTargetId)
$HostContract = Read-OnzoaWindowsHostContract `
    -Path (Join-Path $WindowsRoot 'host\contract.json') `
    -PlatformTargetId $PlatformContract.PlatformTargetId
$ToolContracts = @($BuiltInToolContracts; $HostContract)
$OnzoaRoot = Split-Path -Path $DataRepo -Parent
$ToolManifestPaths = @($ToolContracts | ForEach-Object {
    Join-Path `
        (Join-Path $OnzoaRoot 'data\admin\tools') `
        ($_.ToolId.Replace('/', '\') + "\" + $_.PlatformTargetId +
            "\" + $_.ToolVersion + '\onzoa.tool.json')
})
$HostVersionPointer = Join-Path $OnzoaRoot (
    'data\admin\host\current.' + $PlatformContract.PlatformTargetId
)
$AdminUserCli = Join-Path $OnzoaRoot 'data\admin.exe'
$FirstCandidateMembers = @(
    foreach ($Product in @('tools', 'host', 'user')) {
        $CandidatesRoot = Join-Path `
            $DataRepo `
            "windows.build\$Product\candidates"
        if ([IO.Directory]::Exists($CandidatesRoot)) {
            Get-ChildItem -LiteralPath $CandidatesRoot -Force
        }
    }
)
$ExpectedReleaseRoot = [IO.Path]::GetFullPath(
    (Join-Path $DataRepo 'windows.release')
)
Assert-MainTest `
    -Condition (
        (Split-Path -Path ([string]$First.Root) -Parent).Equals(
            $ExpectedReleaseRoot,
            [StringComparison]::OrdinalIgnoreCase
        ) -and
        $First.Artifacts.Count -eq 5 -and
        [IO.File]::Exists($AdminUserCli) -and
        [IO.File]::Exists($HostVersionPointer) -and
        [IO.File]::ReadAllText(
            $HostVersionPointer,
            [Text.Encoding]::UTF8
        ).TrimEnd("`r", "`n") -ceq $HostContract.ToolVersion -and
        [IO.Directory]::Exists((Join-Path `
            $OnzoaRoot `
            'data\admin\trees\core')) -and
        @($ToolManifestPaths | Where-Object {
            [IO.File]::Exists($_)
        }).Count -eq $ToolContracts.Count -and
        -not [IO.File]::Exists((Join-Path `
            $OnzoaRoot `
            'data\admin\user.json')) -and
        -not [IO.Directory]::Exists((Join-Path `
            $OnzoaRoot `
            'data\admin\runtime')) -and
        $FirstCandidateMembers.Count -eq 0
    ) `
    -Message 'main did not publish one complete Bootstrap Release'
$FirstAdminUserCliWriteTime = (Get-Item `
    -LiteralPath $AdminUserCli).LastWriteTimeUtc
$FirstHostVersionPointerWriteTime = (Get-Item `
    -LiteralPath $HostVersionPointer).LastWriteTimeUtc

$SecondInvocation = @(
    & (Join-Path $WindowsRoot 'main.ps1') 6>&1
)
$SecondResults = @($SecondInvocation | Where-Object {
    $_ -isnot [Management.Automation.InformationRecord]
})
$SecondMessages = @($SecondInvocation | Where-Object {
    $_ -is [Management.Automation.InformationRecord]
} | ForEach-Object { [string]$_.MessageData })
Assert-MainTest `
    -Condition ($SecondResults.Count -eq 1) `
    -Message 'second invocation did not return exactly one Bootstrap Release'
$Second = $SecondResults[0]
$SecondCandidateMembers = @(
    foreach ($Product in @('tools', 'host', 'user')) {
        $CandidatesRoot = Join-Path `
            $DataRepo `
            "windows.build\$Product\candidates"
        if ([IO.Directory]::Exists($CandidatesRoot)) {
            Get-ChildItem -LiteralPath $CandidatesRoot -Force
        }
    }
)
Assert-MainTest `
    -Condition (
        [string]$First.ReleaseId -cmatch '^[a-f0-9]{64}$' -and
        [string]$Second.ReleaseId -cmatch '^[a-f0-9]{64}$' -and
        @($SecondMessages | Where-Object {
            $_ -cmatch '^\[BUILT\] '
        }).Count -eq 5 -and
        @($SecondMessages | Where-Object {
            $_ -cmatch '^\[PUBLISHED\] Bootstrap Release '
        }).Count -eq 1 -and
        (Split-Path -Path ([string]$Second.Root) -Parent).Equals(
            $ExpectedReleaseRoot,
            [StringComparison]::OrdinalIgnoreCase
        ) -and
        $Second.Artifacts.Count -eq 5 -and
        (Get-Item -LiteralPath $AdminUserCli).LastWriteTimeUtc -eq
            $FirstAdminUserCliWriteTime -and
        (Get-Item -LiteralPath $HostVersionPointer).LastWriteTimeUtc -eq
            $FirstHostVersionPointerWriteTime -and
        @($First.Artifacts | Where-Object {
            (Get-Item -LiteralPath $_.Path).Length -gt 0
        }).Count -eq 5 -and
        @($Second.Artifacts | Where-Object {
            (Get-Item -LiteralPath $_.Path).Length -gt 0
        }).Count -eq 5 -and
        $SecondCandidateMembers.Count -eq 0
    ) `
    -Message 'explicit Bootstrap did not preserve a valid bundle Release'

Write-Host '[PASS] Windows Bootstrap main end-to-end' -ForegroundColor Green
