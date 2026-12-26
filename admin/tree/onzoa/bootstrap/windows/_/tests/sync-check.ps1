function Test-OnzoaSyncCheck {
    param([string]$TestRoot, [string]$UserCliPath, [string]$Version)

    $Options = @{ Executable = $UserCliPath; WorkingDirectory = $TestRoot; TimeoutSeconds = 30 }
    $HomeRoot = Join-Path $TestRoot 'admin'
    $Runs = Join-Path $HomeRoot 'run'
    $Count = @(Get-ChildItem -LiteralPath $Runs -Directory).Count
    $Expected = "[OK] core/admin/user/create -> onzoa/core/admin $Version onzoa-admin.exe"
    $Sync = "[OK] core/admin/tool/sync -> onzoa/core/admin $Version onzoa-admin.exe"
    $Reports = @{
        'core/admin/.sync/check' = "$Sync`n$Expected`n2 checked, 0 failed"
        'core/admin/user/create/.sync/check' = "$Expected`n1 checked, 0 failed"
    }
    foreach ($Target in $Reports.Keys) {
        $Check = Invoke-OnzoaCapturedProcess @Options -Arguments @($Target)
        if ($Check.ExitCode -ne 0 -or $Check.Error -or
            $Check.Output -cne $Reports[$Target]) {
            throw "Unexpected $Target report: $($Check.Output) $($Check.Error)"
        }
    }

    $Tree = Join-Path $HomeRoot 'tree\probe'
    $Template = [IO.File]::ReadAllText((Join-Path $HomeRoot 'tree\core\helloworld\skill.toml'))
    $Cases = [ordered]@{
        'parent' = $Template.Replace('onzoa/templates/helloworld', 'missing/vendor/tool')
        'parent\entry' = $Template.Replace('helloworld.exe', 'missing.exe')
        'parent\invalid' = 'invalid'
        'parent\ok' = $Template
        'parent\_\hidden' = 'invalid'
    }
    foreach ($Name in $Cases.Keys) {
        $Directory = [IO.Directory]::CreateDirectory((Join-Path $Tree $Name))
        [IO.File]::WriteAllText((Join-Path $Directory.FullName 'skill.toml'), $Cases[$Name])
    }
    [void][IO.Directory]::CreateDirectory((Join-Path $Tree 'empty'))

    $All = Invoke-OnzoaCapturedProcess @Options -Arguments @('.sync/check')
    $Core = Invoke-OnzoaCapturedProcess @Options -Arguments @('core/.sync/check')
    $Branch = Invoke-OnzoaCapturedProcess @Options -Arguments @('probe/parent/.sync/check')
    $Empty = Invoke-OnzoaCapturedProcess @Options -Arguments @('probe/empty/.sync/check')
    if ($All.ExitCode -ne 1 -or $All.Error -or -not $All.Output.StartsWith($Sync) -or
        -not $All.Output.EndsWith('8 checked, 3 failed') -or
        $Core.ExitCode -ne 0 -or $Core.Error -or -not $Core.Output.EndsWith('4 checked, 0 failed') -or
        $Branch.ExitCode -ne 1 -or $Branch.Error -or -not $Branch.Output.EndsWith('4 checked, 3 failed') -or
        -not $Branch.Output.Contains('[FAIL] probe/parent -> missing/vendor/tool') -or
        -not $Branch.Output.Contains('[FAIL] probe/parent/entry -> onzoa/templates/helloworld') -or
        -not $Branch.Output.Contains('[FAIL] probe/parent/invalid ->') -or
        -not $Branch.Output.Contains('[OK] probe/parent/ok ->') -or
        $Empty.ExitCode -ne 0 -or $Empty.Output -cne '0 checked, 0 failed') {
        throw "Invalid check scope or failure report: $($All.Output) $($All.Error) $($Branch.Output)"
    }

    foreach ($Case in @(
        @('.sync/check', 'core/admin'),
        @('core/.sync/check', '--full'),
        @('core/.sync/check/more'),
        @('core/missing/.sync/check')
    )) {
        $Rejected = Invoke-OnzoaCapturedProcess @Options -Arguments $Case
        if ($Rejected.ExitCode -ne 1 -or $Rejected.Output -or $Rejected.Error -cnotmatch '^\[ERROR\]') {
            throw "Expected a rejected check: $Case"
        }
    }
    if (@(Get-ChildItem -LiteralPath $Runs -Directory).Count -ne $Count -or
        (Test-Path -LiteralPath (Join-Path $HomeRoot 'tool\missing'))) {
        throw 'Check should not create a Run or install a missing tool.'
    }
}
