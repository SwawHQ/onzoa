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
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'builder\context.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $WindowsRoot 'builder\release\pointer.ps1')
. (Join-Path $WindowsRoot 'publication.ps1')

function Get-RootProductCliSnapshot {
    param([string]$Root, [object[]]$Products)

    foreach ($Product in $Products) {
        $Name = [string]$Product.ProductBinary
        $Path = Join-Path $Root $Name
        if (-not (Test-OnzoaPathExists -Path $Path)) { continue }

        # A root executable may be an older user's CLI. Its own record binds
        # the installed bytes independently of the current Bootstrap release.
        $Id = [IO.Path]::GetFileNameWithoutExtension($Name)
        $Cli = Assert-OnzoaRegularFile -Path $Path -Description 'Root user CLI'
        $RecordPath = Assert-OnzoaPathInsideRoot `
            -Path (Join-Path $Root "$Id\user.json") `
            -Root $Root -Activity 'checking a root user CLI'
        $Record = Read-OnzoaJsonFile -Path $RecordPath -Description 'Onzoa user record'
        $Hash = Get-OnzoaFileSha256 -Path $Path
        Assert-RootBuildTest `
            -Condition (
                $Record.schema -ceq 'onzoa.user/v1' -and
                $Record.lifecycle -ceq 'active' -and $Record.userId -ceq $Id -and
                $Cli.Length -eq $Record.userCli.length -and
                $Hash -ceq $Record.userCli.sha256
            ) `
            -Message "unexpected Bootstrap artifact at the root: $Path"
        "$Name $Hash $($Cli.LastWriteTimeUtc.Ticks)"
    }
}

$PlatformContract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $WindowsRoot 'contract.json')
$Contracts = @(Get-OnzoaWindowsProductContracts `
    -WindowsRoot $WindowsRoot `
    -PlatformTargetId $PlatformContract.PlatformTargetId)
$Before = @(Get-RootProductCliSnapshot -Root $RepositoryRoot -Products $Contracts)
& (Join-Path $RepositoryRoot 'build.cmd')
Assert-RootBuildTest `
    -Condition ($LASTEXITCODE -eq 0) `
    -Message "build.cmd exited with $LASTEXITCODE"
$After = @(Get-RootProductCliSnapshot -Root $RepositoryRoot -Products $Contracts)
Assert-RootBuildTest `
    -Condition (($Before -join '|') -ceq ($After -join '|')) `
    -Message 'build.cmd created, removed or modified a root user CLI'

$Context = New-OnzoaWindowsBootstrapContext -DataRepo (Join-Path $RepositoryRoot 'data.repo')
$Installed = Get-OnzoaBootstrapToolchain $Context $PlatformContract -ReadOnly
Assert-RootBuildTest ($Installed.RustRoot -cne $Installed.MsvcRoot) 'toolchains share a slot'
Assert-RootBuildTest (-not (Get-ChildItem -LiteralPath $Installed.MsvcRoot -Filter '*.msi')) `
    'administrative MSI databases leaked into the payload'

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
        (Join-Path $RepositoryRoot 'admin\tools') `
        ($_.ToolId.Replace('/', '\') + "\" + $_.PlatformTargetId +
            "\" + $_.ToolVersion + '\onzoa.tool.json')
})
$HostVersionPointer = Join-Path $RepositoryRoot (
    'admin\host\current.' + $PlatformContract.PlatformTargetId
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
        [IO.Directory]::Exists(
            (Join-Path $RepositoryRoot 'admin\trees\core')
        ) -and
        [IO.File]::Exists(
            (Join-Path $RepositoryRoot 'admin.exe')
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
            (Join-Path $RepositoryRoot 'admin\user.json')
        ) -and
        -not [IO.Directory]::Exists(
            (Join-Path $RepositoryRoot 'admin\runtime')
        ) -and
        $CandidateMembers.Count -eq 0
    ) `
    -Message 'build.cmd did not limit itself to one bundle publication'

Write-Host '[PASS] repository root build.cmd' -ForegroundColor Green
