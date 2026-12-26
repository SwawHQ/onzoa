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
. (Join-Path $WindowsRoot 'builder\context.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $ToolchainRoot '_\environment.ps1')
. (Join-Path $WindowsRoot 'products.ps1')

$Maximum = '18446744073709551615'
$Overflow = '18446744073709551616'
$BoundaryVersion = "$Maximum.$Maximum.$Maximum"
Assert-MainTest ((Assert-OnzoaToolVersion $BoundaryVersion) -ceq $BoundaryVersion) 'valid UInt64 limit rejected'
foreach ($Invalid in "$Overflow.0.0", "0.$Overflow.0", "0.0.$Overflow", '01.0.0', '1.0.0-rc.1') {
    $Rejected = $false
    try {
        [void](Assert-OnzoaToolVersion $Invalid)
    } catch {
        $Rejected = $_.Exception.Message -like 'Tool version*'
    }
    Assert-MainTest $Rejected "invalid tool version accepted: $Invalid"
}

if ([string]::IsNullOrWhiteSpace($DataRepo)) {
    $DataRepo = [IO.Path]::GetFullPath((
        Join-Path (& (Join-Path $WindowsRoot 'root.ps1')) 'data.repo'
    ))
}
$FirstResults = @(& (Join-Path $WindowsRoot 'main.ps1'))
Assert-MainTest `
    -Condition ($FirstResults.Count -eq 1) `
    -Message 'first invocation did not return exactly one Bootstrap Release'
$First = $FirstResults[0]
$PlatformContract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $WindowsRoot 'contract.json')
$BuiltInToolContracts = @(Get-OnzoaWindowsProductContracts -Group tools -PlatformTargetId $PlatformContract.PlatformTargetId)
$HostContract = Get-OnzoaWindowsProductContracts -Group host -PlatformTargetId $PlatformContract.PlatformTargetId
$ToolContracts = @($BuiltInToolContracts; $HostContract)
$OnzoaRoot = Split-Path -Path $DataRepo -Parent
$ToolManifestPaths = @($ToolContracts | ForEach-Object {
    Join-Path `
        (Join-Path $OnzoaRoot 'admin\tool') `
        ($_.ToolId.Replace('/', '\') + "\" + $_.PlatformTargetId +
            "\" + $_.ToolVersion + '\onzoa.tool.json')
})
$HostVersionPointer = Join-Path $OnzoaRoot (
    'admin\host\current.' + $PlatformContract.PlatformTargetId
)
$AdminUserCli = Join-Path $OnzoaRoot 'admin.exe'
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
            'admin\tree\core')) -and
        @($ToolManifestPaths | Where-Object {
            [IO.File]::Exists($_)
        }).Count -eq $ToolContracts.Count -and
        -not [IO.File]::Exists((Join-Path `
            $OnzoaRoot `
            'admin\user.json')) -and
        -not [IO.Directory]::Exists((Join-Path `
            $OnzoaRoot `
            'admin\runtime')) -and
        $FirstCandidateMembers.Count -eq 0
    ) `
    -Message 'main did not publish one complete Bootstrap Release'
$FirstAdminUserCliWriteTime = (Get-Item `
    -LiteralPath $AdminUserCli).LastWriteTimeUtc
$FirstHostVersionPointerWriteTime = (Get-Item `
    -LiteralPath $HostVersionPointer).LastWriteTimeUtc

$Context = New-OnzoaWindowsBootstrapContext -DataRepo $DataRepo
$Installed = Get-OnzoaBootstrapToolchain $Context $PlatformContract -ReadOnly
$Plan = Get-OnzoaToolchainEnvironment $Context $PlatformContract $Installed
$WriteTimes = @{}
foreach ($Release in @($Installed.Rust, $Installed.Msvc)) {
    Assert-MainTest ($Release.Manifest.schema -ceq 'onzoa.tool/v4' -and
        $null -eq $Release.Manifest.PSObject.Properties['executables'] -and
        $null -eq $Release.Manifest.PSObject.Properties['payload']) `
        'expected a v4 manifest and an inline installation'
    $Path = Join-Path $Release.Root 'onzoa.tool.json'
    $WriteTimes[$Path] = [IO.File]::GetLastWriteTimeUtc($Path)
}
foreach ($Path in $Plan.CargoPath, $Plan.CompilerPath, $Plan.ResourceCompilerPath) {
    $WriteTimes[$Path] = [IO.File]::GetLastWriteTimeUtc($Path)
}
$SecondInvocation = @(
    & (Join-Path $WindowsRoot 'main.ps1') 6>&1
)
foreach ($Path in $WriteTimes.Keys) {
    Assert-MainTest ([IO.File]::GetLastWriteTimeUtc($Path) -eq $WriteTimes[$Path]) `
        "repeated build rewrote $Path"
}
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
