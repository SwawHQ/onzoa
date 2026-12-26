function Test-DeepToolchainSkills {
    param($DeepRoot, $DeepContext, $Contract)

    $Options = @{
        Executable = Join-Path $DeepRoot 'admin.exe'
        WorkingDirectory = $DeepRoot
        TimeoutSeconds = 600
    }
    $Prefix = 'onzoa/toolchain/windows'
    foreach ($Node in '_make', 'msvc/_make', 'msvc/verify', 'run') {
        $CliArguments = @("$Prefix/$Node")
        if ($Node -eq 'run') { $CliArguments += @('cargo', '--version') }
        $Result = Invoke-OnzoaCapturedProcess @Options -Arguments $CliArguments
        Assert-DeepPathTest ($Result.ExitCode -eq 0 -and $Result.Error -cmatch '^\[RUN\] [a-f0-9]{32}$') `
            "$Node failed: $($Result.Error) $($Result.Output)"
        if ($Node -eq 'run') {
            Assert-DeepPathTest ($Result.Output -cmatch '^cargo [0-9]') 'missing Cargo version'
        }
    }

    # Resolve the short ToolId directly from a skill, without a toolchain wrapper.
    $NodeRoot = Join-Path $DeepRoot 'admin\tree\probe\compiler'
    [void][IO.Directory]::CreateDirectory($NodeRoot)
    . (Join-Path $ToolchainRoot '_\environment.ps1')
    $Installed = Get-OnzoaBootstrapToolchain $DeepContext $Contract -ReadOnly
    $Plan = Get-OnzoaToolchainEnvironment $DeepContext $Contract $Installed
    $Compiler = $Plan.CompilerPath.Substring($Installed.MsvcRoot.Length + 1).Replace('\', '/')
    $Declaration = @"
schema = "onzoa.skill/v4"
tool = "_/msvc_x64"
version = "$($Contract.MsvcReleaseVersion)"
executable = "$Compiler"
arguments = ["/?"]
"@
    [IO.File]::WriteAllText((Join-Path $NodeRoot 'skill.toml'), $Declaration, [Text.UTF8Encoding]::new($false))
    $Check = Invoke-OnzoaCapturedProcess @Options -Arguments @('probe/compiler/.sync/check')
    Assert-DeepPathTest ($Check.ExitCode -eq 0 -and $Check.Output.Contains(
        "[OK] probe/compiler -> _/msvc_x64 $($Contract.MsvcReleaseVersion) $Compiler"
    )) "short ToolId check failed: $($Check.Error) $($Check.Output)"
    $Call = Invoke-OnzoaCapturedProcess @Options -Arguments @('probe/compiler')
    Assert-DeepPathTest ($Call.ExitCode -eq 0 -and $Call.Error -cmatch '^\[RUN\] [a-f0-9]{32}') `
        "short ToolId invocation failed: $($Call.Error)"

    # Remove only the isolated copy of the MSVC release. Rust must still work.
    $Msvc = Get-OnzoaToolchainReleasePath $DeepContext $Contract msvc
    Remove-OnzoaControlledPathWithRetry -Path $Msvc -ControlledRoot $DeepRoot `
        -Activity 'testing Rust without an MSVC release'
    $Check = Invoke-OnzoaCapturedProcess @Options -Arguments @('probe/compiler/.sync/check')
    Assert-DeepPathTest ($Check.ExitCode -eq 1 -and $Check.Output.Contains('[FAIL] probe/compiler')) `
        'short tool resolution must fail after removal'
    foreach ($Node in 'rust/_make', 'rust/verify') {
        $Result = Invoke-OnzoaCapturedProcess @Options -Arguments @("$Prefix/$Node")
        Assert-DeepPathTest ($Result.ExitCode -eq 0 -and $Result.Output -cmatch '^onzoa/toolchain/rust ') `
            "$Node required MSVC: $($Result.Error)"
    }
    $Missing = Invoke-OnzoaCapturedProcess @Options -Arguments @("$Prefix/msvc/verify")
    Assert-DeepPathTest ($Missing.ExitCode -ne 0 -and -not (Test-OnzoaPathExists $Msvc)) `
        'verify must fail without installing missing MSVC'
}
