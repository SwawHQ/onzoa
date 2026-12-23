[CmdletBinding()]
param(
    [string]$DataRepo = '',
    [string]$ExpectedReleaseId = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-DeepPathTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Deep-path test failed: $Message"
    }
}

if ($null -eq ('OnzoaNativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class OnzoaNativeMethods
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CreateHardLink(
        string newFileName,
        string existingFileName,
        IntPtr securityAttributes);

    public static void CreateFileHardLink(string path, string target)
    {
        if (!CreateHardLink(path, target, IntPtr.Zero))
        {
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }
    }
}
'@
}

function Copy-DeepPathSourceTree {
    param(
        [Parameter(Mandatory = $true)][string]$SourceRoot,
        [Parameter(Mandatory = $true)][string]$DestinationRoot
    )

    $RelativePaths = @(& git -C $SourceRoot `
        -c core.quotePath=false `
        ls-files --cached --others --exclude-standard)
    if ($LASTEXITCODE -ne 0 -or $RelativePaths.Count -eq 0) {
        throw 'Cannot enumerate repository files for the deep-path fixture.'
    }
    foreach ($RelativePath in $RelativePaths) {
        $Source = Resolve-OnzoaChildPath `
            -Root $SourceRoot `
            -RelativePath ([string]$RelativePath) `
            -Description 'deep-path source file'
        if (-not [IO.File]::Exists($Source)) {
            continue
        }
        $Destination = Resolve-OnzoaChildPath `
            -Root $DestinationRoot `
            -RelativePath ([string]$RelativePath) `
            -Description 'deep-path fixture file'
        [void][IO.Directory]::CreateDirectory(
            (Split-Path -Path $Destination -Parent)
        )
        [IO.File]::Copy($Source, $Destination, $false)
    }
}

function Copy-DeepPathToolchainFixture {
    param(
        [Parameter(Mandatory = $true)][string]$SourceRoot,
        [Parameter(Mandatory = $true)][string]$DestinationRoot
    )

    [void][IO.Directory]::CreateDirectory($DestinationRoot)
    $SourcePrefix = $SourceRoot.TrimEnd('\', '/') +
        [IO.Path]::DirectorySeparatorChar
    foreach ($Item in Get-ChildItem -LiteralPath $SourceRoot -Recurse -Force) {
        if (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Deep-path toolchain fixture rejects reparse points: $($Item.FullName)"
        }
        $RelativePath = $Item.FullName.Substring($SourcePrefix.Length)
        $Destination = Resolve-OnzoaChildPath `
            -Root $DestinationRoot `
            -RelativePath $RelativePath `
            -Description 'deep-path toolchain fixture member'
        if ($Item.PSIsContainer) {
            [void][IO.Directory]::CreateDirectory($Destination)
            continue
        }
        [void][IO.Directory]::CreateDirectory(
            (Split-Path -Path $Destination -Parent)
        )
        [OnzoaNativeMethods]::CreateFileHardLink(
            $Destination,
            [string]$Item.FullName
        )
    }
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $WindowsRoot 'builder\context.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'builder\filesystem.ps1')
. (Join-Path $WindowsRoot 'builder\path-budget.ps1')
. (Join-Path $WindowsRoot 'builder\process.ps1')
. (Join-Path $WindowsRoot 'products.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')

$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$SourceContext = New-OnzoaWindowsBootstrapContext -DataRepo $DataRepo
$Contract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $WindowsRoot 'contract.json')
$ToolContracts = @(Get-OnzoaWindowsProductContracts -Group tools -PlatformTargetId $Contract.PlatformTargetId)
$DevContracts = @($ToolContracts | Where-Object {
    $_.ToolId -ceq 'onzoa/core/dev'
})
if ($DevContracts.Count -ne 1) {
    throw 'Deep-path test requires exactly one Dev Tool contract.'
}
$DevContract = $DevContracts[0]
$SourceToolchain = Get-OnzoaValidToolchain `
    -Context $SourceContext `
    -Contract $Contract
if ($null -eq $SourceToolchain) {
    throw 'Deep-path test requires the Contract toolchain to be installed.'
}

$FixtureParent = Split-Path -Path $RepositoryRoot -Parent
$Token = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$LeafPrefix = "onzoa-path-$Token-"
$LeafLength = 60 - $FixtureParent.Length - 1
if ($LeafLength -lt $LeafPrefix.Length) {
    throw "Cannot place a 60-character fixture below: $FixtureParent"
}
$DeepLeaf = $LeafPrefix + ('d' * ($LeafLength - $LeafPrefix.Length))
$DeepRoot = [IO.Path]::GetFullPath((Join-Path $FixtureParent $DeepLeaf))
$ParentPrefix = $FixtureParent.TrimEnd('\', '/') +
    [IO.Path]::DirectorySeparatorChar
if ($DeepRoot.Length -ne 60 -or
    -not $DeepRoot.StartsWith(
        $ParentPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Deep-path fixture root is outside its verified parent: $DeepRoot"
}

try {
    [void][IO.Directory]::CreateDirectory($DeepRoot)
    Copy-DeepPathSourceTree `
        -SourceRoot $RepositoryRoot `
        -DestinationRoot $DeepRoot
    $DeepDataRepo = Join-Path $DeepRoot 'data.repo'
    $DeepContext = New-OnzoaWindowsBootstrapContext `
        -DataRepo $DeepDataRepo
    foreach ($Component in @($SourceToolchain.Rust, $SourceToolchain.Msvc)) {
        foreach ($Root in @($Component.Root, $Component.PayloadRoot)) {
            $Relative = $Root.Substring($SourceContext.ToolsRoot.Length + 1)
            Copy-DeepPathToolchainFixture -SourceRoot $Root `
                -DestinationRoot (Join-Path $DeepContext.ToolsRoot $Relative)
        }
    }

    $Results = @(& (Join-Path $DeepRoot 'admin\tree\onzoa\bootstrap\windows\_\main.ps1'))
    Assert-DeepPathTest `
        -Condition ($Results.Count -eq 1) `
        -Message 'deep Bootstrap did not return exactly one Release'
    $Release = $Results[0]
    if ($ExpectedReleaseId) {
        Assert-DeepPathTest `
            -Condition ($Release.ReleaseId -ceq $ExpectedReleaseId) `
            -Message ("relocating the checkout changed the ReleaseId from " +
                "$ExpectedReleaseId to $($Release.ReleaseId)")
    }
    $LongestNativePath = Assert-OnzoaNativeTreePathBudget `
        -Root $DeepContext.DataRepo `
        -Description 'Deep-path native tree'
    $LongestToolPath = Assert-OnzoaNativeTreePathBudget `
        -Root $DeepContext.ToolsRoot -Description 'Deep-path installed tools'
    if ($LongestToolPath.Length -gt $LongestNativePath.Length) {
        $LongestNativePath = $LongestToolPath
    }
    Assert-DeepPathTest `
        -Condition (
            $DeepRoot.Length -eq 60 -and
            ([string]$LongestNativePath).Length -le 240 -and
            $Release.Artifacts.Count -eq 5 -and
            [IO.File]::Exists((Join-Path `
                $DeepRoot `
                ('admin\tool\onzoa\core\dev\' +
                    $DevContract.PlatformTargetId + '\' +
                    $DevContract.ToolVersion + '\' +
                    'onzoa.tool.json')))
        ) `
        -Message 'deep build exceeded its declared repository or native budget'

    # A second build must preserve user CLIs even when their names coincide
    # with all five Bootstrap artifacts. Only populate the isolated copy.
    $UserClis = @{}
    try {
        . (Join-Path $PSScriptRoot 'core-make.ps1')
        Test-DeepCoreMake $DeepRoot $Release
        $Bootstrap = Invoke-OnzoaCapturedProcess `
            -Executable (Join-Path $DeepRoot 'admin.exe') `
            -Arguments @('onzoa/bootstrap/windows') `
            -WorkingDirectory $DeepRoot `
            -TimeoutSeconds 1800
        Assert-DeepPathTest `
            -Condition ($Bootstrap.ExitCode -eq 0 -and $Bootstrap.Error -cmatch '^\[RUN\] [a-f0-9]{32}') `
            -Message "Bootstrap skill failed: $($Bootstrap.Error) $($Bootstrap.Output)"
        Assert-DeepPathTest `
            -Condition ([IO.File]::ReadAllText($Release.ReleasePointerPath).Trim() -ceq $Release.ReleaseId) `
            -Message 'the bootstrap skill selected a different ReleaseId from Stage-0'
        foreach ($Id in @('user', 'helloworld', 'onzoa-dev', 'onzoa-admin', 'onzoa-host')) {
            $Create = Invoke-OnzoaCapturedProcess `
                -Executable (Join-Path $DeepRoot 'admin.exe') `
                -Arguments @('core/admin/user/create', $Id) `
                -WorkingDirectory $DeepRoot `
                -TimeoutSeconds 30
            Assert-DeepPathTest `
                -Condition ($Create.ExitCode -eq 0) `
                -Message "could not create $Id in the deep fixture: $($Create.Error)"
            $Cli = Join-Path $DeepRoot "$Id.exe"
            $UserClis[$Cli] = Get-OnzoaFileSha256 -Path $Cli
        }
    } finally {
        $HostPrefix = Join-Path $DeepRoot 'admin\tool\onzoa\core\host\'
        Get-Process onzoa-host -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Path -and $_.Path.StartsWith($HostPrefix, [StringComparison]::OrdinalIgnoreCase)
            } | ForEach-Object {
                $_.Kill()
                if (-not $_.WaitForExit(10000)) {
                    throw "Deep fixture Host did not exit: $($_.Id)"
                }
            }
    }
    $RootTest = Join-Path $DeepRoot 'admin\tree\onzoa\bootstrap\windows\_\tests\root-build.ps1'
    & $RootTest | Out-Null
    foreach ($Cli in $UserClis.Keys) {
        Assert-DeepPathTest `
            -Condition ((Get-OnzoaFileSha256 -Path $Cli) -ceq $UserClis[$Cli]) `
            -Message "root build changed the installed user CLI: $Cli"
    }

    try {
        . (Join-Path $PSScriptRoot 'toolchain-skills.ps1')
        Test-DeepToolchainSkills $DeepRoot $DeepContext $Contract

        foreach ($MutableRoot in @(
            (Join-Path $DeepRoot 'admin\tree\onzoa'),
            $DeepContext.BuildRoot,
            $DeepContext.PayloadRoot,
            (Join-Path $DeepContext.ToolsRoot 'onzoa\toolchain'),
            $DeepContext.StageRoot,
            $DeepContext.CacheRoot
        )) {
            if (Test-OnzoaPathExists -Path $MutableRoot) {
                Remove-OnzoaControlledPathWithRetry `
                    -Path $MutableRoot `
                    -ControlledRoot $DeepRoot `
                    -Activity 'making deep native build data unavailable at runtime'
            }
        }
        $Variable = Invoke-OnzoaCapturedProcess `
            -Executable (Join-Path $DeepRoot 'admin.exe') `
            -Arguments @('.var', 'ONZOA_USER_HOME') -WorkingDirectory $DeepRoot
        Assert-DeepPathTest ($Variable.ExitCode -eq 0 -and
            $Variable.Output.Contains("ONZOA_USER_HOME = $DeepRoot\admin")) `
            "embedded variable lookup depended on removed sources: $($Variable.Error)"
        $Invocation = Invoke-OnzoaCapturedProcess `
            -Executable (Join-Path $DeepRoot 'admin.exe') `
            -Arguments @('core/helloworld', 'Deep') -WorkingDirectory $DeepRoot
        Assert-DeepPathTest ($Invocation.ExitCode -eq 0 -and $Invocation.Output -ceq 'Hello, Deep!') `
            "installed tools required the removed build data: $($Invocation.Error)"
    } finally {
        Get-Process onzoa-host -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Path -and $_.Path.StartsWith($HostPrefix, [StringComparison]::OrdinalIgnoreCase)
            } | ForEach-Object {
                $_.Kill()
                [void]$_.WaitForExit(10000)
            }
    }

    $Artifacts = @{}
    foreach ($Artifact in $Release.Artifacts) {
        $Artifacts[[string]$Artifact.Name] = [string]$Artifact.Path
    }
    $Core = Invoke-OnzoaCapturedProcess `
        -Executable $Artifacts['helloworld.exe'] `
        -Arguments @('Deep') `
        -WorkingDirectory $Release.Root
    $DevUserHome = Join-Path $DeepRoot 'deep'
    [void][IO.Directory]::CreateDirectory($DevUserHome)
    $InstalledDev = Join-Path `
        $DeepRoot `
        ('admin\tool\onzoa\core\dev\' +
            $DevContract.PlatformTargetId + '\' +
            $DevContract.ToolVersion + '\onzoa-dev.exe')
    $Dev = Invoke-OnzoaCapturedProcess `
        -Executable $InstalledDev `
        -Arguments @('dev/bun/mode', 'managed') `
        -WorkingDirectory $Release.Root `
        -EnvironmentVariables @{
            ONZOA_USER_HOME = $DevUserHome
        }
    $UserCli = Invoke-OnzoaCapturedProcess `
        -Executable $Artifacts['user.exe'] `
        -Arguments @() `
        -WorkingDirectory $Release.Root
    Assert-DeepPathTest `
        -Condition (
            $Core.ExitCode -eq 0 -and
            $Core.Output -ceq 'Hello, Deep!' -and
            $Dev.ExitCode -eq 0 -and
            $Dev.Output -ceq 'managed' -and
            [IO.File]::Exists((Join-Path `
                $DevUserHome `
                'export\dev\bun\mode\mode.json')) -and
            $UserCli.ExitCode -eq 1 -and
            $UserCli.Error -cmatch '^\[ERROR\] ' -and
            -not [IO.Directory]::Exists((Join-Path `
                $DeepRoot `
                'admin\runtime')) -and
            -not [IO.File]::Exists((Join-Path `
                $DeepRoot `
                'admin\user.json'))
        ) `
        -Message 'published executables depended on unavailable native data'

    Write-Host (
        "[PASS] Windows Bootstrap 60-character deep path " +
        "(longest native path $(([string]$LongestNativePath).Length))"
    ) -ForegroundColor Green
} finally {
    if ([IO.Directory]::Exists($DeepRoot)) {
        Remove-OnzoaControlledPathWithRetry `
            -Path $DeepRoot `
            -ControlledRoot $FixtureParent `
            -Activity 'cleaning the deep-path fixture'
    }
}
