[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-RustInventoryTest {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw "Rust inventory test failed: $Message"
    }
}

function Write-RustInventoryFixtureFile {
    param([string]$Root, [string]$RelativePath, [string]$Content)
    $Path = Join-Path $Root $RelativePath
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    [IO.File]::WriteAllText(
        $Path,
        $Content,
        [Text.UTF8Encoding]::new($false)
    )
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $WindowsRoot 'builder\contract.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot 'rust\_\inventory.ps1')
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')
$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
$ControlledRoot = Join-Path $TestRoot 'controlled'
$RustRoot = Join-Path $ControlledRoot 'rust'
$JunctionPath = ''

try {
    [void][IO.Directory]::CreateDirectory($RustRoot)
    $Contract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $WindowsRoot 'contract.json')
    $RustupContent = 'rustup fixture bytes'
    $Contract.RustupInitLength = [Text.Encoding]::UTF8.GetByteCount(
        $RustupContent
    )
    $Contract.RustupInitSha256 = Get-OnzoaTextSha256 `
        -Value $RustupContent
    foreach ($RelativePath in Get-OnzoaRustRequiredPaths `
        -Contract $Contract) {
        Write-RustInventoryFixtureFile `
            -Root $RustRoot `
            -RelativePath $RelativePath `
            -Content "fixture:$RelativePath"
    }
    $Probe = [pscustomobject][ordered]@{
        rustupVersion = [string]$Contract.RustupInitVersion
        rustcVersion = [string]$Contract.RustToolchain
        rustcCommit = '1111111111111111111111111111111111111111'
        cargoVersion = '1.97.1'
        host = [string]$Contract.PlatformTargetId
    }
    $Record = New-OnzoaRustInstallRecord `
        -Contract $Contract `
        -Probe $Probe `
        -RustRoot $RustRoot `
        -ControlledRoot $ControlledRoot
    Assert-RustInventoryTest `
        -Condition (Test-OnzoaRustInstallRecord `
            -Record $Record `
            -Contract $Contract `
            -RustRoot $RustRoot `
            -ControlledRoot $ControlledRoot) `
        -Message 'fresh Rust receipt failed its fast validation'
    Assert-RustInventoryTest `
        -Condition (Test-OnzoaRustInstallRecord `
            -Record $Record `
            -Contract $Contract `
            -RustRoot $RustRoot `
            -ControlledRoot $ControlledRoot `
            -Full) `
        -Message 'fresh Rust receipt failed its full audit'
    Assert-RustInventoryTest `
        -Condition (
            $null -eq $Record.PSObject.Properties['files'] -and
            $null -eq $Record.PSObject.Properties['criticalFiles']
        ) `
        -Message 'Rust receipt still stores the complete file inventory'
    Assert-RustInventoryTest `
        -Condition (@(Get-OnzoaRustRequiredPaths `
            -Contract $Contract | Where-Object { $_ -like '*rustfmt*' }
        ).Count -eq 0) `
        -Message 'cold Rust contract still requires rustfmt'

    $CargoPath = Join-Path $RustRoot 'bin\cargo.exe'
    $CargoOriginal = [IO.File]::ReadAllText($CargoPath)
    [IO.File]::WriteAllText($CargoPath, 'tampered')
    Assert-RustInventoryTest (Test-OnzoaRustInstallRecord $Record $Contract $RustRoot $ControlledRoot) `
        'fast selection must not hash the executable'
    Assert-RustInventoryTest `
        -Condition (-not (Test-OnzoaRustInstallRecord `
            -Record $Record `
            -Contract $Contract `
            -RustRoot $RustRoot `
            -ControlledRoot $ControlledRoot -Full)) `
        -Message 'Rust file tampering passed the recorded inventory'
    [IO.File]::WriteAllText(
        $CargoPath,
        $CargoOriginal,
        [Text.UTF8Encoding]::new($false)
    )

    $Unexpected = Join-Path $RustRoot 'unexpected.exe'
    [IO.File]::WriteAllText($Unexpected, 'unexpected')
    Assert-RustInventoryTest `
        -Condition (
            (Test-OnzoaRustInstallRecord `
                -Record $Record `
                -Contract $Contract `
                -RustRoot $RustRoot `
                -ControlledRoot $ControlledRoot) -and
            -not (Test-OnzoaRustInstallRecord `
                -Record $Record `
                -Contract $Contract `
                -RustRoot $RustRoot `
                -ControlledRoot $ControlledRoot `
                -Full)
        ) `
        -Message 'Rust fast/full inventory boundary is incorrect'
    [IO.File]::Delete($Unexpected)

    $Malformed = ConvertFrom-Json -InputObject (
        $Record | ConvertTo-Json -Depth 12
    )
    $Malformed | Add-Member -NotePropertyName unknown -NotePropertyValue 1
    Assert-RustInventoryTest `
        -Condition (-not (Test-OnzoaRustInstallRecord `
            -Record $Malformed `
            -Contract $Contract `
            -RustRoot $RustRoot `
            -ControlledRoot $ControlledRoot)) `
        -Message 'Rust record accepted an unknown field'

    $ExternalRoot = Join-Path $TestRoot 'external'
    [void][IO.Directory]::CreateDirectory($ExternalRoot)
    $Sentinel = Join-Path $ExternalRoot 'sentinel.txt'
    [IO.File]::WriteAllText($Sentinel, 'preserve')
    $JunctionPath = Join-Path $RustRoot 'linked'
    [void](New-Item `
        -ItemType Junction `
        -Path $JunctionPath `
        -Target $ExternalRoot)
    Assert-RustInventoryTest `
        -Condition ((Test-OnzoaRustInstallRecord `
            -Record $Record `
            -Contract $Contract `
            -RustRoot $RustRoot `
            -ControlledRoot $ControlledRoot) -and
            -not (Test-OnzoaRustInstallRecord `
                -Record $Record `
                -Contract $Contract `
                -RustRoot $RustRoot `
                -ControlledRoot $ControlledRoot `
                -Full) -and
            [IO.File]::Exists($Sentinel)) `
        -Message 'Rust fast/full junction boundary is incorrect'
    [IO.Directory]::Delete($JunctionPath)
    $JunctionPath = ''
} finally {
    if (-not [string]::IsNullOrWhiteSpace($JunctionPath) -and
        [IO.Directory]::Exists($JunctionPath)) {
        [IO.Directory]::Delete($JunctionPath)
    }
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}

Write-Host '[PASS] Windows Bootstrap Rust inventory' -ForegroundColor Green
