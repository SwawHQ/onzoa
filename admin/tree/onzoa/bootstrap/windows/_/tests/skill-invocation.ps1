[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$WindowsRoot = Split-Path -Path $PSScriptRoot -Parent
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $WindowsRoot 'builder\context.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
. (Join-Path $WindowsRoot 'builder\process.ps1')
. (Join-Path $WindowsRoot 'publication.ps1')
. (Join-Path $WindowsRoot 'tool-publication.ps1')
. (Join-Path $WindowsRoot 'admin-initialization.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\environment.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $PSScriptRoot 'onzoa-user.ps1')
. (Join-Path $PSScriptRoot 'script-invocation.ps1')
. (Join-Path $PSScriptRoot 'sync-check.ps1')
. (Join-Path $PSScriptRoot 'local-sync.ps1')
. (Join-Path $PSScriptRoot 'variable.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')

$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$PlatformContract = Read-OnzoaWindowsBootstrapContract `
    -Path (Join-Path $WindowsRoot 'contract.json')
$ToolContracts = @(Get-OnzoaWindowsProductContracts -Group tools -PlatformTargetId $PlatformContract.PlatformTargetId)
$HelloworldContracts = @($ToolContracts | Where-Object {
    $_.ToolId -ceq 'onzoa/templates/helloworld'
})
$DevContracts = @($ToolContracts | Where-Object {
    $_.ToolId -ceq 'onzoa/core/dev'
})
$AdminContracts = @($ToolContracts | Where-Object {
    $_.ToolId -ceq 'onzoa/core/admin'
})
if ($HelloworldContracts.Count -ne 1 -or $DevContracts.Count -ne 1 -or
    $AdminContracts.Count -ne 1) {
    throw 'Skill invocation test requires Helloworld, Dev, and Admin contracts.'
}
$HelloworldContract = $HelloworldContracts[0]
$DevContract = $DevContracts[0]
$HostContract = Get-OnzoaWindowsProductContracts -Group host -PlatformTargetId $PlatformContract.PlatformTargetId

foreach ($Product in $ToolContracts) {
    if ($Product.ToolVersion -cne $HostContract.ToolVersion) {
        throw "Expected $($Product.ToolId) and Host to use the same development version."
    }
}

$SharedContext = New-OnzoaWindowsBootstrapContext -DataRepo $DataRepo
$Toolchain = Get-OnzoaBootstrapToolchain `
    -Context $SharedContext `
    -Contract $PlatformContract
$Plan = Get-OnzoaToolchainEnvironment `
    -Context $SharedContext `
    -Contract $PlatformContract `
    -Toolchain $Toolchain
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
try {
    $Context = New-OnzoaWindowsBootstrapContext `
        -DataRepo (Join-Path $TestRoot 'data.repo')
    $Candidates = New-OnzoaWindowsCandidates -Context $Context -Plan $Plan `
        -PlatformTargetId $PlatformContract.PlatformTargetId
    $Releases = @(Publish-OnzoaWindowsProducts `
        -Context $Context `
        @Candidates)
    if ($Releases.Count -ne 1) {
        throw 'Skill invocation test requires one Bootstrap Release.'
    }

    $ToolAdminRoot = Join-Path $TestRoot 'admin'
    [void][IO.Directory]::CreateDirectory((Join-Path $ToolAdminRoot 'tree'))
    Copy-Item `
        -LiteralPath (Join-Path $RepositoryRoot 'admin\tree\core') `
        -Destination (Join-Path $ToolAdminRoot 'tree\core') `
        -Recurse
    $PublishedTools = @(Publish-OnzoaWindowsBootstrapTools `
        -Context $Context `
        -BootstrapRelease $Releases[0])
    if ($PublishedTools.Count -ne ($ToolContracts.Count + 1)) {
        throw 'Skill invocation fixture must publish every startup Tool Release.'
    }
    $HostToolReleases = @($PublishedTools | Where-Object {
        [string]$_.ToolId -ceq $HostContract.ToolId
    })
    if ($HostToolReleases.Count -ne 1) {
        throw 'Skill invocation fixture requires one Host Tool Release.'
    }
    $AdminHost = Initialize-OnzoaWindowsAdmin `
        -Context $Context `
        -BootstrapRelease $Releases[0] `
        -HostToolRelease $HostToolReleases[0]
    $UserCliArtifacts = @($Releases[0].Artifacts | Where-Object {
        [string]$_.Name -ceq 'user.exe'
    })
    if ($UserCliArtifacts.Count -ne 1) {
        throw 'Skill invocation fixture requires one User CLI.'
    }
    [IO.File]::WriteAllBytes(
        [string]$AdminHost.UserCliPath,
        [byte[]]@(0)
    )
    $AdminHost = Initialize-OnzoaWindowsAdmin `
        -Context $Context `
        -BootstrapRelease $Releases[0] `
        -HostToolRelease $HostToolReleases[0]
    $PublishedUserCli = Get-Item -LiteralPath $AdminHost.UserCliPath -Force
    $AdminPublicationResidues = @(Get-ChildItem `
        -LiteralPath $TestRoot `
        -Force | Where-Object {
            [string]$_.Name -cmatch '^\.admin-[a-f0-9]{32}\.tmp(?:\.backup)?$'
        })
    if ([long]$PublishedUserCli.Length -ne
            [long]$UserCliArtifacts[0].Length -or
        (Get-OnzoaFileSha256 -Path $AdminHost.UserCliPath) -cne
            [string]$UserCliArtifacts[0].Sha256 -or
        $AdminPublicationResidues.Count -ne 0) {
        throw 'Admin User CLI replacement was not atomic and complete.'
    }
    $HostVersion = [IO.File]::ReadAllText(
        [string]$AdminHost.HostVersionPointerPath,
        [Text.Encoding]::UTF8
    ).TrimEnd("`r", "`n")
    $AdminHostMembers = @(Get-ChildItem `
        -LiteralPath (Join-Path $ToolAdminRoot 'host') `
        -Force)
    if ($HostVersion -cne $HostContract.ToolVersion -or
        @($AdminHostMembers | Where-Object {
            [string]$_.Name -ceq 'onzoa-host.exe' -or
            [string]$_.Name -ceq 'manifest.json'
        }).Count -ne 0) {
        throw 'Admin Host version pointer layout is invalid.'
    }
    [IO.Directory]::Move(
        [string]$Context.DataRepo,
        ([string]$Context.DataRepo + '.hidden')
    )

    $PointerPath = [string]$AdminHost.HostVersionPointerPath
    [IO.File]::Delete($PointerPath)
    $MissingPointer = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/helloworld') `
        -WorkingDirectory $TestRoot
    if ($MissingPointer.ExitCode -ne 1 -or
        $MissingPointer.Error -cnotmatch '^\[ERROR\] Cannot connect') {
        throw 'User CLI did not reject a missing Host version pointer.'
    }
    [IO.File]::WriteAllText(
        $PointerPath,
        "1.*`n",
        [Text.UTF8Encoding]::new($false)
    )
    $InvalidPointer = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/helloworld') `
        -WorkingDirectory $TestRoot
    if ($InvalidPointer.ExitCode -ne 1 -or
        $InvalidPointer.Error -cnotmatch '^\[ERROR\] Cannot connect') {
        throw 'User CLI did not reject a non-exact Host version pointer.'
    }
    [IO.File]::WriteAllText(
        $PointerPath,
        "$($HostContract.ToolVersion)`n",
        [Text.UTF8Encoding]::new($false)
    )
    $HostExecutablePath = [string]$AdminHost.HostToolRelease.ExecutablePath
    $HiddenHostExecutablePath = "$HostExecutablePath.hidden"
    [IO.File]::Move($HostExecutablePath, $HiddenHostExecutablePath)
    try {
        $MissingHostExecutable = Invoke-OnzoaCapturedProcess `
            -Executable $AdminHost.UserCliPath `
            -Arguments @('core/helloworld') `
            -WorkingDirectory $TestRoot
        if ($MissingHostExecutable.ExitCode -ne 1 -or
            $MissingHostExecutable.Error -cnotmatch '^\[ERROR\] Cannot connect') {
            throw 'User CLI did not reject a missing Onzoa Host.'
        }
    } finally {
        [IO.File]::Move($HiddenHostExecutablePath, $HostExecutablePath)
    }
    $ConcurrentCalls = @('Onzoa', 'One', 'Two', 'Three') | ForEach-Object {
        $Info = [Diagnostics.ProcessStartInfo]::new()
        $Info.FileName = [string]$AdminHost.UserCliPath
        $Info.Arguments = "core/helloworld $_"
        $Info.WorkingDirectory = $TestRoot
        $Info.UseShellExecute = $false
        $Info.CreateNoWindow = $true
        $Info.RedirectStandardOutput = $true
        $Info.RedirectStandardError = $true
        $Process = [Diagnostics.Process]::Start($Info)
        $Process | Add-Member -NotePropertyName ExpectedOutput `
            -NotePropertyValue "Hello, $_!"
        $Process | Add-Member -NotePropertyName OutputTask `
            -NotePropertyValue $Process.StandardOutput.ReadToEndAsync()
        $Process | Add-Member -NotePropertyName ErrorTask `
            -NotePropertyValue $Process.StandardError.ReadToEndAsync()
        $Process
    }
    foreach ($Process in $ConcurrentCalls) {
        if (-not $Process.WaitForExit(30000)) {
            $Process.Kill()
            throw 'Concurrent Admin User CLI invocation timed out.'
        }
        $Process.WaitForExit()
        $ErrorText = ([string]$Process.ErrorTask.Result).Trim()
        $RunMatch = [regex]::Match(
            $ErrorText,
            '^\[RUN\] (?<id>[a-f0-9]{32})$'
        )
        if ($Process.ExitCode -ne 0 -or
            ([string]$Process.OutputTask.Result).TrimEnd("`r", "`n") -cne
                [string]$Process.ExpectedOutput -or
            -not $RunMatch.Success) {
            throw 'Concurrent Admin User CLI invocation returned a bad result.'
        }
        $Process | Add-Member -NotePropertyName RunId `
            -NotePropertyValue $RunMatch.Groups['id'].Value
        $Process.Dispose()
    }
    $AdminRunsRoot = Join-Path $ToolAdminRoot 'run'
    $ConcurrentRuns = @(Get-ChildItem `
        -LiteralPath $AdminRunsRoot `
        -Directory `
        -Force)
    $ReturnedRunIds = @($ConcurrentCalls | ForEach-Object {
        [string]$_.RunId
    })
    if ($ConcurrentRuns.Count -ne $ConcurrentCalls.Count -or
        @($ReturnedRunIds | Select-Object -Unique).Count -ne
            $ConcurrentCalls.Count) {
        throw 'Concurrent Skill invocations did not create one Run per call.'
    }
    $HelloRelease = $PublishedTools | Where-Object { $_.ToolId -ceq $HelloworldContract.ToolId }
    foreach ($Run in $ConcurrentRuns) {
        $RunRecordPath = Join-Path $Run.FullName 'run.json'
        $RunNodePath = Join-Path $Run.FullName 'core\helloworld'
        $RunRecord = Get-Content `
            -LiteralPath $RunRecordPath `
            -Raw | ConvertFrom-Json
        if ([string]$Run.Name -cnotmatch '^[a-f0-9]{32}$' -or
            [string]$RunRecord.schema -cne 'onzoa.run/v3' -or
            $RunRecord.toolRelease.executable -cne 'helloworld.exe' -or
            $null -ne $RunRecord.toolRelease.PSObject.Properties['declaredInventorySha256'] -or
            $RunRecord.toolRelease.executableLength -ne $HelloRelease.Length -or
            $null -ne $RunRecord.toolRelease.PSObject.Properties['executableSha256'] -or
            [string]$RunRecord.runId -cne [string]$Run.Name -or
            [string]$RunRecord.target.skillTreeId -cne 'core' -or
            [string]$RunRecord.target.skillPath -cne 'helloworld' -or
            [string]$RunRecord.target.method -cne 'node' -or
            [string]$RunRecord.toolRelease.tool -cne
                'onzoa/templates/helloworld' -or
            [string]$RunRecord.toolRelease.version -cne
                [string]$HelloworldContract.ToolVersion -or
            [string]$RunRecord.result.state -cne 'completed' -or
            [int]$RunRecord.result.exitCode -ne 0 -or
            @($RunRecord.argumentsUtf16).Count -ne 1 -or
            -not [IO.Directory]::Exists($RunNodePath) -or
            $ReturnedRunIds -cnotcontains [string]$Run.Name) {
            throw "Run record or node working directory is invalid: $($Run.FullName)"
        }
    }
    $FixtureHosts = @(Get-Process onzoa-host -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Path -eq $HostExecutablePath
        })
    if ($FixtureHosts.Count -ne 1) {
        throw 'Concurrent cold start did not leave exactly one Admin Host.'
    }
    $EnglishHelp = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/.help') `
        -WorkingDirectory $TestRoot `
        -TimeoutSeconds 30
    $ExpectedEnglishHelp = @(
        ('core'.PadRight(16) + '# Browse the built-in Core skills.'),
        ('core/admin'.PadRight(16) + '# Administer Onzoa.'),
        ('core/dev'.PadRight(16) + '# Manage development tools.'),
        ('core/helloworld'.PadRight(16) + '# [run] Print a greeting.')
    ) -join "`n"
    if ($EnglishHelp.ExitCode -ne 0 -or
        $EnglishHelp.Output -cne $ExpectedEnglishHelp -or
        -not [string]::IsNullOrEmpty($EnglishHelp.Error)) {
        throw 'Core skill tree root Help did not return the default English path list.'
    }
    $ChineseHelp = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/.help', '3', '--language', 'zh-CN') `
        -WorkingDirectory $TestRoot `
        -TimeoutSeconds 30
    $ExpectedChineseHelp = @(
        ('core'.PadRight(16) + '# 浏览内置 Core 技能。'),
        ('core/admin'.PadRight(16) + '# 管理 Onzoa。'),
        ('core/admin/tool'.PadRight(16) + '# 管理共享工具。'),
        ('core/admin/tool/sync'.PadRight(32) + '# [run] 从本地目录导入工具。'),
        ('core/admin/user'.PadRight(16) + '# 管理 Onzoa 用户。'),
        ('core/admin/user/create'.PadRight(32) + '# [run] 创建 Onzoa 用户。'),
        ('core/dev'.PadRight(16) + '# 管理开发工具。'),
        ('core/dev/bun'.PadRight(16) + '# 管理 Bun 运行时。'),
        ('core/dev/bun/mode'.PadRight(32) + '# [run] 查看或更改 Bun 模式。'),
        ('core/helloworld'.PadRight(16) + '# [run] 输出问候语。')
    ) -join "`n"
    if ($ChineseHelp.ExitCode -ne 0 -or
        $ChineseHelp.Output -cne $ExpectedChineseHelp -or
        -not [string]::IsNullOrEmpty($ChineseHelp.Error)) {
        throw 'Core skill tree root Help did not return the requested Chinese path list.'
    }
    $CategoryHelp = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/dev/.help', '2') `
        -WorkingDirectory $TestRoot `
        -TimeoutSeconds 30
    $ExpectedCategoryHelp = @(
        ('core/dev'.PadRight(16) + '# Manage development tools.'),
        ('core/dev/bun'.PadRight(16) + '# Manage the Bun runtime.'),
        ('core/dev/bun/mode'.PadRight(32) + '# [run] Read or change the Bun mode.')
    ) -join "`n"
    if ($CategoryHelp.ExitCode -ne 0 -or
        $CategoryHelp.Output -cne $ExpectedCategoryHelp -or
        -not [string]::IsNullOrEmpty($CategoryHelp.Error)) {
        throw 'Category Help did not return the selected bounded path list.'
    }
    $VerboseHelp = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/.help', '-v') `
        -WorkingDirectory $TestRoot `
        -TimeoutSeconds 30
    $RunsAfterHelp = @(Get-ChildItem `
        -LiteralPath $AdminRunsRoot `
        -Directory `
        -Force)
    if ($VerboseHelp.ExitCode -ne 1 -or
        -not [string]::IsNullOrEmpty($VerboseHelp.Output) -or
        $VerboseHelp.Error -cne
            '[ERROR] usage: /.help [depth] [--language en|zh|zh-CN]' -or
        $RunsAfterHelp.Count -ne $ConcurrentRuns.Count) {
        throw 'Help options or no-Run boundary are invalid.'
    }
    $ReservedTreeInvocation = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/helloworld/.tree') `
        -WorkingDirectory $TestRoot `
        -TimeoutSeconds 30
    $RunsAfterReservedTree = @(Get-ChildItem `
        -LiteralPath $AdminRunsRoot `
        -Directory `
        -Force)
    if ($ReservedTreeInvocation.ExitCode -ne 1 -or
        -not [string]::IsNullOrEmpty($ReservedTreeInvocation.Output) -or
        $ReservedTreeInvocation.Error -cne
            "[ERROR] Host invocation method '/.tree' is not implemented" -or
        $RunsAfterReservedTree.Count -ne $ConcurrentRuns.Count) {
        throw 'Reserved tree method was not rejected before creating a Run.'
    }
    $InvalidInvocation = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/helloworld', 'one', 'two') `
        -WorkingDirectory $TestRoot `
        -TimeoutSeconds 30
    $InvalidRunMatch = [regex]::Match(
        $InvalidInvocation.Error,
        '^\[RUN\] (?<id>[a-f0-9]{32})\r?\nusage: helloworld \[recipient\]$'
    )
    if ($InvalidInvocation.ExitCode -ne 2 -or
        -not [string]::IsNullOrEmpty($InvalidInvocation.Output) -or
        -not $InvalidRunMatch.Success) {
        throw 'Admin User CLI did not preserve tool stderr and exit code 2.'
    }
    $CompletedRuns = @(Get-ChildItem `
        -LiteralPath $AdminRunsRoot `
        -Directory `
        -Force | ForEach-Object {
            Get-Content `
                -LiteralPath (Join-Path $_.FullName 'run.json') `
                -Raw | ConvertFrom-Json
        })
    if ($CompletedRuns.Count -ne ($ConcurrentCalls.Count + 1) -or
        @($CompletedRuns | Where-Object {
            [string]$_.result.state -ceq 'completed' -and
            [int]$_.result.exitCode -eq 2 -and
            [string]$_.runId -ceq $InvalidRunMatch.Groups['id'].Value
        }).Count -ne 1) {
        throw 'Nonzero tool exit was not preserved in its Run record.'
    }

    Test-OnzoaSyncCheck -TestRoot $TestRoot -UserCliPath $AdminHost.UserCliPath `
        -Version $AdminContracts[0].ToolVersion
    Test-OnzoaScriptInvocation -TestRoot $TestRoot -UserCliPath $AdminHost.UserCliPath `
        -DevVersion $DevContract.ToolVersion
    Test-OnzoaVariables -TestRoot $TestRoot -UserCliPath $AdminHost.UserCliPath `
        -HelloworldVersion $HelloworldContract.ToolVersion
    Test-OnzoaUserCreation `
        -TestRoot $TestRoot `
        -ToolAdminRoot $ToolAdminRoot `
        -AdminHost $AdminHost `
        -PlatformTargetId $PlatformContract.PlatformTargetId `
        -HostToolVersion $HostContract.ToolVersion

    Test-OnzoaLocalSync -TestRoot $TestRoot -UserCliPath $AdminHost.UserCliPath `
        -Version $HelloworldContract.ToolVersion -Platform $PlatformContract.PlatformTargetId

    $TestEnvironment = [ordered]@{}
    foreach ($Entry in $Plan.EnvironmentVariables.GetEnumerator()) {
        $TestEnvironment[$Entry.Key] = $Entry.Value
    }
    $TestEnvironment['ONZOA_TEST_TOOLCHAIN_ROOT'] = $SharedContext.OnzoaRoot
    $TestEnvironment['ONZOA_TEST_RUST_VERSION'] = $PlatformContract.RustReleaseVersion
    $TestEnvironment['ONZOA_TEST_MSVC_VERSION'] = $PlatformContract.MsvcReleaseVersion
    $TestEnvironment['ONZOA_TEST_RUST_ENTRIES'] = (@(
        $Plan.CargoPath, $Plan.RustcPath, $Plan.RustdocPath
    ) | ForEach-Object { $_.Substring($Toolchain.RustRoot.Length + 1).Replace('\', '/') }) -join ';'
    $TestEnvironment['ONZOA_TEST_MSVC_ENTRIES'] = (@(
        $Plan.CompilerPath, $Plan.LinkerPath, $Plan.LibrarianPath, $Plan.ResourceCompilerPath
    ) | ForEach-Object { $_.Substring($Toolchain.MsvcRoot.Length + 1).Replace('\', '/') }) -join ';'
    $TestEnvironment['ONZOA_TEST_ONZOA_ROOT'] = `
        $TestRoot
    $TestEnvironment['ONZOA_TEST_HELLOWORLD_VERSION'] = `
        [string]$HelloworldContract.ToolVersion
    $TestEnvironment['ONZOA_TEST_DEV_VERSION'] = `
        [string]$DevContract.ToolVersion
    $TestEnvironment['ONZOA_TEST_PLATFORM_TARGET_ID'] = `
        [string]$PlatformContract.PlatformTargetId
    $WorkspaceManifest = Join-Path $RepositoryRoot 'admin\tree\onzoa\core\_\Cargo.toml'
    $CargoTargetRoot = Join-Path $TestRoot 'cargo-target'
    $RustTargetConfiguration = (
        "target.$($PlatformContract.PlatformTargetId).rustflags=" +
        '["-C","target-feature=+crt-static"]'
    )
    $Result = Invoke-OnzoaCapturedProcess `
        -Executable $Plan.CargoPath `
        -Arguments @(
            '--config', $RustTargetConfiguration,
            'test',
            '--locked',
            '--manifest-path', $WorkspaceManifest,
            '--package', 'onzoa-protocol',
            '--lib',
            '--target', $PlatformContract.PlatformTargetId,
            '--target-dir', $CargoTargetRoot,
            'tool_release::tests::installed_tests::isolated_installed_',
            '--',
            '--ignored'
        ) `
        -WorkingDirectory (Join-Path $RepositoryRoot 'admin\tree\onzoa\core\_') `
        -EnvironmentVariables $TestEnvironment `
        -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables `
        -TimeoutSeconds 1800
    if ($Result.ExitCode -ne 0 -or $Result.Output -notmatch '3 passed') {
        throw (
            "Installed Skill invocation failed with exit code $($Result.ExitCode). " +
            "$($Result.Error) $($Result.Output)"
        ).Trim()
    }

    Write-Host '[PASS] isolated installed Skill invocation' `
        -ForegroundColor Green
} finally {
    Get-Process onzoa-host -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Path -like (Join-Path $TestRoot `
                'admin\tool\onzoa\core\host\*\*\onzoa-host.exe')
        } |
        Stop-Process -Force
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}
