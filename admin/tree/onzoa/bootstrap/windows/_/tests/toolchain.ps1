[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$WindowsRoot = Split-Path -Path $PSScriptRoot -Parent
. (Join-Path $WindowsRoot 'builder\context.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $ToolchainRoot '_\environment.ps1')

function Assert-ToolchainTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Toolchain test failed: $Message"
    }
}

function Write-ToolchainFixtureFile {
    param([string]$Root, [string]$RelativePath, [string]$Content)

    $Path = Resolve-OnzoaChildPath `
        -Root $Root `
        -RelativePath $RelativePath `
        -Description 'toolchain fixture file'
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    [IO.File]::WriteAllText(
        $Path,
        $Content,
        [Text.UTF8Encoding]::new($false)
    )
}

$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')
$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
$PreviousRustFlags = [Environment]::GetEnvironmentVariable('RUSTFLAGS', 'Process')
try {
    $FixtureData = Join-Path $TestRoot 'data.repo'
    $Context = New-OnzoaWindowsBootstrapContext -DataRepo $FixtureData
    Assert-ToolchainTest `
        -Condition (
            (Split-Path -Path $TestRoot -Parent) -ceq
                (Join-Path $DataRepo 'windows.test\runs')
        ) `
        -Message 'test run was not isolated below windows.test'
    Assert-ToolchainTest `
        -Condition (
            [string]$Context.DataRepo -ceq
                [IO.Path]::GetFullPath($FixtureData) -and
            [string]$Context.BootstrapReleaseRoot -ceq
                (Join-Path $FixtureData 'windows.release') -and
            [string]$Context.BuildRoot -ceq
                (Join-Path $FixtureData 'windows.build') -and
            [string]$Context.ToolsRoot -ceq
                (Join-Path $TestRoot 'admin\tool') -and
            [string]$Context.StageRoot -ceq
                (Join-Path $FixtureData 'windows.stage') -and
            [string]$Context.CacheRoot -ceq
                (Join-Path $FixtureData 'windows.cache') -and
            [string]$Context.LockRoot -ceq
                (Join-Path $FixtureData 'windows.locks') -and
            [string]$Context.LogRoot -ceq
                (Join-Path $FixtureData 'windows.logs') -and
            [string]$Context.RustupStageRoot -ceq
                (Join-Path $FixtureData 'windows.stage\rustup') -and
            [string]$Context.DownloadRoot -ceq
                (Join-Path $FixtureData 'windows.cache\downloads') -and
            [string]$Context.CargoHome -ceq
                (Join-Path $FixtureData 'windows.cache\cargo') -and
            -not (Test-Path -LiteralPath (Join-Path $TestRoot 'data')) -and
            -not (Test-Path -LiteralPath (
                Join-Path $TestRoot 'bootstrap.windows'
            ))
        ) `
        -Message 'flat DataRepo layout is invalid'
    $Contract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $WindowsRoot 'contract.json')
    $RustupContent = 'rustup fixture'
    $Contract.RustupInitLength = [Text.Encoding]::UTF8.GetByteCount(
        $RustupContent
    )
    $Contract.RustupInitSha256 = Get-OnzoaTextSha256 `
        -Value $RustupContent
    $RustRoot = Join-Path $Context.StageRoot 'r'
    $MsvcRoot = Join-Path $Context.StageRoot 'm'
    [void][IO.Directory]::CreateDirectory($RustRoot)
    [void][IO.Directory]::CreateDirectory($MsvcRoot)

    foreach ($RelativePath in Get-OnzoaRustRequiredPaths `
        -Contract $Contract) {
        Write-ToolchainFixtureFile `
            -Root $RustRoot `
            -RelativePath $RelativePath `
            -Content "fixture:$RelativePath"
    }
    $Probe = [pscustomobject][ordered]@{
        rustupVersion = [string]$Contract.RustupInitVersion
        rustcVersion = [string]$Contract.RustToolchain
        rustcCommit = '1111111111111111111111111111111111111111'
        cargoVersion = [string]$Contract.RustToolchain
        host = [string]$Contract.PlatformTargetId
    }
    $RustRecord = New-OnzoaRustInstallRecord `
        -Contract $Contract `
        -Probe $Probe `
        -RustRoot $RustRoot `
        -ControlledRoot $Context.DataRepo

    $ToolVersion = '14.51.36231'
    $SdkVersion = '10.0.28000.0'
    foreach ($RelativePath in Get-OnzoaMsvcRequiredPaths `
        -ToolVersion $ToolVersion `
        -SdkVersion $SdkVersion) {
        Write-ToolchainFixtureFile `
            -Root $MsvcRoot `
            -RelativePath $RelativePath `
            -Content "fixture:$RelativePath"
    }
    foreach ($RelativeDirectory in @(
        "VC\Tools\MSVC\$ToolVersion\lib\x64"
        "Windows Kits\10\bin\$SdkVersion\x64\ucrt"
        "Windows Kits\10\Include\$SdkVersion\shared"
        "Windows Kits\10\Include\$SdkVersion\winrt"
        "Windows Kits\10\Include\$SdkVersion\cppwinrt"
    )) {
        [void][IO.Directory]::CreateDirectory((Join-Path $MsvcRoot $RelativeDirectory))
    }
    $MsvcPayload = [pscustomobject]@{
        FileName = 'fixture.vsix'
        LeafName = 'fixture.vsix'
        Url = 'https://download.visualstudio.microsoft.com/fixture.vsix'
        DeclaredSize = 123
        Length = 120
        Sha256 = Get-OnzoaTextSha256 -Value 'fixture-vsix'
    }
    $MsvcRecord = New-OnzoaMsvcInstallRecord `
        -Contract $Contract `
        -Recipe ([pscustomobject]@{
            ManifestUrl = [string]$Contract.MsvcManifestUrl
            ManifestLength = [long]$Contract.MsvcManifestLength
            ManifestSha256 = [string]$Contract.MsvcManifestSha256
            ToolPackageVersion = '14.51'
            SdkPackageId = 'Win11SDK_10'
        }) `
        -Versions ([pscustomobject]@{
            ToolVersion = $ToolVersion
            SdkVersion = $SdkVersion
        }) `
        -UsedPayloads @($MsvcPayload) `
        -MsvcRoot $MsvcRoot `
        -ControlledRoot $Context.DataRepo
    $Rust = Publish-OnzoaToolchainComponent $Context $Contract rust $RustRecord $RustRoot
    $Msvc = Publish-OnzoaToolchainComponent $Context $Contract msvc $MsvcRecord $MsvcRoot
    $RustRoot = $Rust.Root
    $MsvcRoot = $Msvc.Root
    Assert-ToolchainTest ($RustRoot -ceq (Join-Path $Context.ToolsRoot (
        "onzoa\toolchain\rust\$($Contract.PlatformTargetId)\$($Contract.RustReleaseVersion)"
    ))) 'Rust must use the standard release directory'
    Assert-ToolchainTest ($MsvcRoot -ceq (Join-Path $Context.ToolsRoot (
        "_\msvc_x64\$($Contract.MsvcReleaseVersion)"
    ))) 'MSVC must use its short release directory'
    Assert-ToolchainTest ($Msvc.Manifest.tool -ceq '_/msvc_x64' -and
        [IO.File]::Exists((Join-Path $MsvcRoot "Windows Kits\10\bin\$SdkVersion\x64\rc.exe")) -and
        $null -eq $Msvc.Manifest.PSObject.Properties['executables'] -and
        $null -eq $Rust.Manifest.PSObject.Properties['executables'] -and
        $null -eq $Msvc.Manifest.PSObject.Properties['payload'] -and
        $null -eq $Rust.Manifest.PSObject.Properties['payload']) 'unexpected toolchain layout'
    $Toolchain = Get-OnzoaValidToolchain `
        -Context $Context `
        -Contract $Contract
    Assert-ToolchainTest `
        -Condition ($null -ne $Toolchain) `
        -Message 'complete inline toolchain was not trusted'
    Assert-ToolchainTest `
        -Condition (Test-OnzoaToolchainFullInventory `
            -Context $Context `
            -Contract $Contract) `
        -Message 'inline toolchain failed its explicit full audit'
    [Environment]::SetEnvironmentVariable('RUSTFLAGS', 'ambient', 'Process')
    $EnvironmentBefore = [Environment]::GetEnvironmentVariables('Process')
    $Plan = Get-OnzoaToolchainEnvironment `
        -Context $Context `
        -Contract $Contract `
        -Toolchain $Toolchain
    $EnvironmentAfter = [Environment]::GetEnvironmentVariables('Process')
    $EnvironmentUnchanged = $EnvironmentBefore.Count -eq $EnvironmentAfter.Count
    if ($EnvironmentUnchanged) {
        foreach ($Name in [string[]]@($EnvironmentBefore.Keys)) {
            if (-not $EnvironmentAfter.Contains($Name) -or
                [string]$EnvironmentAfter[$Name] -cne
                    [string]$EnvironmentBefore[$Name]) {
                $EnvironmentUnchanged = $false
                break
            }
        }
    }
    Assert-ToolchainTest `
        -Condition (
            $EnvironmentUnchanged -and
            $Plan.EnvironmentVariables.Contains('CARGO_HOME') -and
            $Plan.EnvironmentVariables.Contains('Path') -and
            -not $Plan.EnvironmentVariables.Contains('RUSTUP_HOME') -and
            -not $Plan.EnvironmentVariables.Contains('RUSTUP_TOOLCHAIN') -and
            [string]$Plan.CargoPath -ceq
                (Join-Path $RustRoot 'bin\cargo.exe') -and
            $Plan.UnsetEnvironmentVariables -contains 'RUSTFLAGS'
        ) `
        -Message 'environment plan mutated its parent or omitted isolation facts'

    foreach ($Case in @(
        @{ Root = $Msvc.Root; File = 'onzoa.tool.json'; Field = 'tool'; Value = '_/other' }
        @{ Root = $Msvc.Root; File = 'onzoa.tool.json'; Field = 'platformTargetId'; Value = 'other' }
        @{ Root = $Rust.Root; File = 'onzoa.tool.json'; Field = 'platformTargetId'; Value = 'wrong' }
        @{ Root = $Rust.Root; File = 'onzoa.tool.json'; Field = 'payload'; Value = @{
            locator = 'abcdef0'; payloadId = ('f' * 64)
        } }
        @{ Root = $Rust.Root; File = 'onzoa.tool.json'; Field = 'inventory'; Value = @{
            schema = 'onzoa.file-inventory/v1'; fileCount = 4; totalLength = 100; sha256 = 'invalid'
        } }
        @{ Root = $Rust.Root; File = 'onzoa.tool.json'; Field = 'version'; Value = '2.3.4' }
        @{ Root = $Rust.Root; File = 'onzoa.tool.json'; Field = 'executables'; Value = @{ 'cargo.exe' = '../cargo.exe' } }
    )) {
        $Path = Join-Path $Case.Root $Case.File
        $Original = [IO.File]::ReadAllBytes($Path)
        $Invalid = Read-OnzoaJsonFile $Path 'test manifest'
        $Invalid | Add-Member -NotePropertyName $Case.Field -NotePropertyValue $Case.Value -Force
        [IO.File]::WriteAllText($Path, (ConvertTo-OnzoaJsonText $Invalid))
        Assert-ToolchainTest ($null -eq (Get-OnzoaValidToolchain $Context $Contract)) `
            "accepted invalid $($Case.File) field $($Case.Field)"
        [IO.File]::WriteAllBytes($Path, $Original)
    }

    # A stale sidecar is an unexpected file, not an inventory exclusion.
    $Extra = Join-Path $RustRoot 'onzoa.payload.json'
    Assert-ToolchainTest (-not (Test-Path -LiteralPath $Extra)) 'unexpected sidecar manifest'
    [IO.File]::WriteAllText($Extra, 'unexpected')
    Assert-ToolchainTest ($null -ne (Get-OnzoaValidToolchain $Context $Contract)) 'fast check scanned all files'
    Assert-ToolchainTest (-not (Test-OnzoaToolchainFullInventory $Context $Contract)) 'audit missed an extra file'
    [IO.File]::Delete($Extra)
    $Nested = Join-Path $RustRoot 'bin\onzoa.tool.json'
    [IO.File]::WriteAllText($Nested, 'unexpected')
    Assert-ToolchainTest (-not (Test-OnzoaToolchainFullInventory $Context $Contract)) 'audit excluded nested manifest'
    [IO.File]::Delete($Nested)

    # A release must not replace a manifest supplied by the staged tree.
    $Contract.RustReleaseVersion = '2.0.0'
    $Next = Join-Path $Context.StageRoot 'next'
    foreach ($RelativePath in Get-OnzoaRustRequiredPaths $Contract) {
        Write-ToolchainFixtureFile $Next $RelativePath "fixture:$RelativePath"
    }
    $Reserved = Join-Path $Next 'onzoa.tool.json'
    [IO.File]::WriteAllText($Reserved, 'unexpected')
    $Rejected = $false
    try {
        [void](Publish-OnzoaToolchainComponent $Context $Contract rust $RustRecord $Next)
    } catch {
        $Rejected = $_.Exception.Message -like '*Reserved manifest path*'
    }
    Assert-ToolchainTest ($Rejected -and [IO.File]::ReadAllText($Reserved) -ceq 'unexpected') `
        'staging overwrote a reserved manifest'
    [IO.File]::Delete($Reserved)

    $Extra = Join-Path $Next 'unexpected'
    [IO.File]::WriteAllText($Extra, 'unexpected')
    $Rejected = $false
    try {
        [void](Publish-OnzoaToolchainComponent $Context $Contract rust $RustRecord $Next)
    } catch {
        $Rejected = $_.Exception.Message -like '*full inventory*'
    }
    $NextTarget = Get-OnzoaToolchainReleasePath $Context $Contract rust
    Assert-ToolchainTest ($Rejected -and -not [IO.Directory]::Exists($NextTarget)) `
        'published a damaged toolchain release'
    [IO.File]::Delete($Extra)
    [IO.File]::Delete((Join-Path $Next 'onzoa.tool.json'))
    $NextRelease = Publish-OnzoaToolchainComponent $Context $Contract rust $RustRecord $Next
    Assert-ToolchainTest ($NextRelease.Root -ceq $NextTarget -and $NextTarget -cne $RustRoot -and
        [IO.File]::Exists((Join-Path $RustRoot 'bin\cargo.exe')) -and
        [IO.File]::Exists((Join-Path $NextTarget 'bin\cargo.exe'))) 'versions must be self-contained'
    Assert-ToolchainTest ((Get-OnzoaValidToolchain $Context $Contract).MsvcRoot -ceq $MsvcRoot) 'MSVC moved'

    $Compiler = Join-Path $MsvcRoot "VC\Tools\MSVC\$ToolVersion\bin\Hostx64\x64\cl.exe"
    [IO.File]::AppendAllText($Compiler, 'damage')
    Assert-ToolchainTest ($null -ne (Get-OnzoaValidToolchain $Context $Contract)) 'fast check hashed cl.exe'
    Assert-ToolchainTest (-not (Test-OnzoaToolchainFullInventory $Context $Contract)) 'audit missed damage'
    [IO.File]::Delete($Compiler)
    Assert-ToolchainTest ($null -eq (Get-OnzoaValidToolchain $Context $Contract)) 'accepted missing compiler'

    $Rejected = $false
    try { [void](Get-OnzoaBootstrapToolchain $Context $Contract) } catch { $Rejected = $true }
    Assert-ToolchainTest ($Rejected -and [IO.Directory]::Exists($MsvcRoot)) 'corrupt release was replaced'
    Write-Host '[PASS] Windows Bootstrap inline toolchain' -ForegroundColor Green
} finally {
    [Environment]::SetEnvironmentVariable(
        'RUSTFLAGS',
        $PreviousRustFlags,
        'Process'
    )
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}
