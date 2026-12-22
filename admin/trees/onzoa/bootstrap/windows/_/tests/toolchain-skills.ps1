function Test-DeepToolchainSkills {
    param($DeepRoot, $DeepContext, $Contract)

    $Options = @{
        Executable = Join-Path $DeepRoot 'admin.exe'
        WorkingDirectory = $DeepRoot
        TimeoutSeconds = 600
    }
    $Prefix = 'onzoa/toolchain/windows'
    foreach ($Node in 'setup', 'msvc/install', 'msvc/verify', 'run') {
        $CliArguments = @("$Prefix/$Node")
        if ($Node -eq 'run') { $CliArguments += @('cargo', '--version') }
        $Result = Invoke-OnzoaCapturedProcess @Options -Arguments $CliArguments
        Assert-DeepPathTest ($Result.ExitCode -eq 0 -and $Result.Error -cmatch '^\[RUN\] [a-f0-9]{32}$') `
            "$Node failed: $($Result.Error) $($Result.Output)"
        if ($Node -eq 'run') {
            Assert-DeepPathTest ($Result.Output -cmatch '^cargo [0-9]') 'missing Cargo version'
        }
    }

    # Remove only the isolated copy of the MSVC release. Rust must still work.
    $Msvc = Get-OnzoaToolchainReleasePath $DeepContext $Contract msvc
    Remove-OnzoaControlledPathWithRetry -Path $Msvc -ControlledRoot $DeepRoot `
        -Activity 'testing Rust without an MSVC release'
    foreach ($Node in 'rust/install', 'rust/verify') {
        $Result = Invoke-OnzoaCapturedProcess @Options -Arguments @("$Prefix/$Node")
        Assert-DeepPathTest ($Result.ExitCode -eq 0 -and $Result.Output -cmatch '^onzoa/toolchain/rust ') `
            "$Node required MSVC: $($Result.Error)"
    }
    $Missing = Invoke-OnzoaCapturedProcess @Options -Arguments @("$Prefix/msvc/verify")
    Assert-DeepPathTest ($Missing.ExitCode -ne 0 -and -not (Test-OnzoaPathExists $Msvc)) `
        'verify must fail without installing missing MSVC'
}
