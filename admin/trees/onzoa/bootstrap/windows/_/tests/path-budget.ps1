[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-PathBudgetTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Path budget test failed: $Message"
    }
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'tools\contract.ps1')
. (Join-Path $WindowsRoot 'host\contract.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')

$Contract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $WindowsRoot 'contract.json')
$FixtureParent = Split-Path -Path $RepositoryRoot -Parent
$Token = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$LeafPrefix = "onzoa-path-$Token-"
$LeafLength = 60 - $FixtureParent.Length - 1
if ($LeafLength -lt $LeafPrefix.Length) {
    throw "Cannot place path-budget fixtures below: $FixtureParent"
}
$BoundaryLeaf = $LeafPrefix + ('b' * ($LeafLength - $LeafPrefix.Length))
$BoundaryRoot = [IO.Path]::GetFullPath((
    Join-Path $FixtureParent $BoundaryLeaf
))
$OverlongRoot = $BoundaryRoot + 'x'
$OverlongChild = Join-Path $OverlongRoot 'repo'
$AliasRoot = [IO.Path]::GetFullPath((
    Join-Path $FixtureParent "onzoa-alias-$Token"
))
$AliasChild = Join-Path $AliasRoot 'repo'

Assert-PathBudgetTest `
    -Condition (
        $BoundaryRoot.Length -eq 60 -and
        $OverlongRoot.Length -eq 61 -and
        $AliasChild.Length -le 60
    ) `
    -Message 'physical path fixtures do not exercise the 60-character boundary'

try {
    [void][IO.Directory]::CreateDirectory($BoundaryRoot)
    [void][IO.Directory]::CreateDirectory($OverlongChild)
    [void](New-Item `
        -ItemType Junction `
        -Path $AliasRoot `
        -Target $OverlongRoot `
        -ErrorAction Stop)

    [void](Assert-OnzoaRepositoryRootPathBudget `
        -RepositoryRoot $BoundaryRoot)
    $DataRepo = Join-Path $BoundaryRoot 'data.repo'
    $Context = [pscustomobject][ordered]@{
        DataRepo = $DataRepo
        RustupStageRoot = Join-Path $DataRepo 'windows.stage\rustup'
        ToolsRoot = Join-Path $BoundaryRoot 'admin\tools'
        PayloadRoot = Join-Path $BoundaryRoot 'admin\tools\_'
        StageRoot = Join-Path $DataRepo 'windows.stage'
    }
    Assert-OnzoaToolchainInstallPathBudget `
        -Context $Context `
        -Contract $Contract

    # Only the MSVC install path exceeds the budget for this synthetic root.
    $MsvcSuffix = "\$('a' * 12)\" +
        'Windows Kits\10\Include\10.0.28000.0\cppwinrt\winrt\impl\' +
        'windows.applicationmodel.appointments.appointmentsprovider.0.h'
    $LongContext = $Context.PSObject.Copy()
    $LongContext.PayloadRoot = 'C:\' + ('x' * (241 - 3 - $MsvcSuffix.Length))
    $InstallRejected = $false
    try {
        Assert-OnzoaToolchainInstallPathBudget `
            -Context $LongContext -Contract $Contract
    } catch {
        $InstallRejected = $_.Exception.Message -match 'measured 241' -and
            $_.Exception.Message.Contains('Windows Kits\')
    }
    Assert-PathBudgetTest -Condition $InstallRejected `
        -Message 'a 241-character MSVC install path was not rejected'

    $Tools = @(Read-OnzoaWindowsToolContracts `
        -Path (Join-Path $WindowsRoot 'tools\contract.json') `
        -PlatformTargetId $Contract.PlatformTargetId)
    $HostContract = Read-OnzoaWindowsHostContract `
        -Path (Join-Path $WindowsRoot 'host\contract.json') `
        -PlatformTargetId $Contract.PlatformTargetId
    $UserId = 'u' * (Get-OnzoaWindowsPathBudget).MaximumUserIdLength
    Assert-PathBudgetTest -Condition ($UserId.Length -eq 16) `
        -Message 'the maximum UserId length changed unexpectedly'
    $RuntimePaths = @(
        Join-Path $BoundaryRoot "$UserId.exe"
        Join-Path $BoundaryRoot "$UserId\host\current.$($Contract.PlatformTargetId)"
        foreach ($Tool in @($Tools; $HostContract)) {
            $ToolRoot = Join-Path $BoundaryRoot (
                'admin\tools\' + $Tool.ToolId.Replace('/', '\') +
                "\$($Tool.PlatformTargetId)\$($Tool.ToolVersion)"
            )
            Join-Path $ToolRoot $Tool.ProductBinary
            Join-Path $ToolRoot 'onzoa.tool.json'
        }
    )
    [void](Assert-OnzoaNativePathBudget -Paths $RuntimePaths `
        -Description '60-character OnzoaRoot with shared Tool Releases')

    foreach ($Tool in @($Tools; $HostContract)) {
        $Product = if ($Tool.ToolId -ceq 'onzoa/core/host') { 'host' } else { 'tools' }
        [void](Assert-OnzoaNativePathBudget `
            -Paths (Get-OnzoaCargoPlannedPaths `
                -TargetRoot (Join-Path $DataRepo "windows.build\$Product") `
                -PlatformTargetId $Tool.PlatformTargetId `
                -Package $Tool.ProductPackage `
                -Binary $Tool.BuildBinary) `
            -Description '60-character repository Cargo plan')
    }

    $OverlongRepositoryRejected = $false
    try {
        [void](Assert-OnzoaRepositoryRootPathBudget `
            -RepositoryRoot $OverlongRoot)
    } catch {
        $OverlongRepositoryRejected = $_.Exception.Message -match 'measured 61'
    }
    Assert-PathBudgetTest `
        -Condition $OverlongRepositoryRejected `
        -Message 'a 61-character repository root was not rejected early'

    $AliasRepositoryRejected = $false
    try {
        [void](Assert-OnzoaRepositoryRootPathBudget `
            -RepositoryRoot $AliasChild)
    } catch {
        $AliasRepositoryRejected = $_.Exception.Message -match (
            'reparse point|direct long physical path'
        )
    }
    Assert-PathBudgetTest `
        -Condition $AliasRepositoryRejected `
        -Message 'a short reparse-point view bypassed the physical root budget'

    foreach ($EntryPoint in @(
        'main.ps1',
        '..\..\..\toolchain\windows\setup\_\main.ps1',
        '..\..\..\toolchain\windows\run\_\main.ps1',
        '..\..\..\toolchain\windows\rust\install\_\main.ps1',
        '..\..\..\toolchain\windows\rust\verify\_\main.ps1',
        '..\..\..\toolchain\windows\msvc\install\_\main.ps1',
        '..\..\..\toolchain\windows\msvc\verify\_\main.ps1',
        'tools\build.ps1',
        'host\build.ps1',
        'user\build.ps1'
    )) {
        $Command = Get-Command (Join-Path $WindowsRoot $EntryPoint)
        Assert-PathBudgetTest `
            -Condition (-not $Command.Parameters.ContainsKey('DataRepo')) `
            -Message "$EntryPoint still exposes a production DataRepo override"
    }

    $BoundaryNativePath = 'C:\' + ('a' * 237)
    $AcceptedNativePath = Assert-OnzoaNativePathBudget `
        -Paths @($BoundaryNativePath) `
        -Description 'Synthetic native path'
    Assert-PathBudgetTest `
        -Condition ($AcceptedNativePath.Length -eq 240) `
        -Message 'a native path at the 240-character limit was rejected'

    $OverlongNativePathRejected = $false
    try {
        [void](Assert-OnzoaNativePathBudget `
            -Paths @('C:\' + ('a' * 238)) `
            -Description 'Synthetic native path')
    } catch {
        $OverlongNativePathRejected = $_.Exception.Message -match 'measured 241'
    }
    Assert-PathBudgetTest `
        -Condition $OverlongNativePathRejected `
        -Message 'a 241-character native path was not rejected early'

    Write-Host '[PASS] Windows Bootstrap path budget' -ForegroundColor Green
} finally {
    if ([IO.Directory]::Exists($AliasRoot)) {
        [IO.Directory]::Delete($AliasRoot, $false)
    }
    if ([IO.Directory]::Exists($OverlongChild)) {
        [IO.Directory]::Delete($OverlongChild, $false)
    }
    if ([IO.Directory]::Exists($OverlongRoot)) {
        [IO.Directory]::Delete($OverlongRoot, $false)
    }
    if ([IO.Directory]::Exists($BoundaryRoot)) {
        [IO.Directory]::Delete($BoundaryRoot, $false)
    }
}
