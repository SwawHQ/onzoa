[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-ToolchainLocatorTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Toolchain locator test failed: $Message"
    }
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $WindowsRoot 'builder\context.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')

$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
try {
    $Context = New-OnzoaWindowsBootstrapContext -DataRepo (Join-Path $TestRoot 'data.repo')

    $Platform = 'x86_64-pc-windows-msvc'
    $Fixture = Join-Path $Context.OnzoaRoot 'fixture'
    [void][IO.Directory]::CreateDirectory($Fixture)
    [IO.File]::WriteAllText((Join-Path $Fixture 'file'), 'sample')
    $Files = @(Get-OnzoaPayloadFileRecords $Fixture $Context.OnzoaRoot)
    $Inventory = Get-OnzoaFileInventorySummary $Files 'sample'
    $PayloadId = Get-OnzoaPayloadId $Platform $Inventory.sha256
    $Short = $PayloadId.Substring(0, 7)
    $Selection = Get-OnzoaPayloadSelection $Context $PayloadId $Platform
    Assert-ToolchainLocatorTest ($Selection.Locator -ceq $Short) 'expected a seven-digit locator'
    [IO.Directory]::Move($Fixture, $Selection.Path)

    $Other = $Short + ('a' * 57)
    $Collision = Get-OnzoaPayloadSelection $Context $Other $Platform
    Assert-ToolchainLocatorTest ($Collision.Locator -ceq $Other.Substring(0, 8)) 'collision did not grow locator'

    $Long = $PayloadId.Substring(0, 8)
    $LongPath = Join-Path $Context.PayloadRoot $Long
    [IO.Directory]::Move($Selection.Path, $LongPath)
    $Reused = Get-OnzoaPayloadSelection $Context $PayloadId $Platform
    Assert-ToolchainLocatorTest ($Reused.Locator -ceq $Long) 'existing longer locator was not reused'

    [IO.File]::AppendAllText((Join-Path $LongPath 'file'), 'damage')
    $Rejected = $false
    try {
        [void](Get-OnzoaPayloadSelection $Context $PayloadId $Platform)
    } catch {
        $Rejected = $_.Exception.Message -like '*full inventory does not match locator*'
    }
    Assert-ToolchainLocatorTest $Rejected 'damaged payload treated as an available slot'

    # Model all six occupied prefixes locally, without relying on real digest collisions.
    & {
        function Get-OnzoaPayloadLocatorIdentity {
            param($Path, $Context, $PlatformTargetId)
            $Prefix = [IO.Path]::GetFileName($Path)
            return $Prefix.PadRight(64, 'e')
        }
        $Rejected = $false
        try {
            [void](Get-OnzoaPayloadSelection $Context ('d' * 64) $Platform)
        } catch {
            $Rejected = $_.Exception.Message -like '*collision exhausted prefixes 7 through 12*'
        }
        Assert-ToolchainLocatorTest $Rejected 'locator selection exceeded its 12-character bound'
    }

    Write-Host '[PASS] Windows Bootstrap toolchain locator' `
        -ForegroundColor Green
} finally {
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}
