function Test-OnzoaVariables {
    param([string]$TestRoot, [string]$UserCliPath, [string]$HelloworldVersion)

    $Options = @{ Executable = $UserCliPath; WorkingDirectory = $TestRoot; TimeoutSeconds = 30 }
    $UserHome = Join-Path $TestRoot 'admin'
    $Runs = Join-Path $UserHome 'run'
    $Count = @(Get-ChildItem $Runs -Directory).Count
    $Tree = Join-Path $UserHome 'tree\sample'
    $Group = Join-Path $Tree 'group'
    $Node = Join-Path $Group 'probe'
    $Implementation = Join-Path $Node '_'
    [void][IO.Directory]::CreateDirectory($Implementation)
    $Utf8 = [Text.UTF8Encoding]::new($false)
    $Header = 'schema = "onzoa.var/v1"' + "`n"
    [IO.File]::WriteAllText((Join-Path $UserHome 'var.toml'), $Header + @'
BASE = "home"
GREETING = "${BASE} ${SUFFIX}"
[SUFFIX]
value = "world"
'@, $Utf8)
    [IO.File]::WriteAllText((Join-Path $Tree 'var.toml'), $Header + @'
[BASE]
value = "tree"
'@, $Utf8)
    [IO.File]::WriteAllText((Join-Path $Group 'var.toml'), $Header + @'
BASE = "group"
[SUFFIX]
value = "branch"
export = false
'@, $Utf8)
    $NodeVars = Join-Path $Node 'var.toml'
    [IO.File]::WriteAllText($NodeVars, $Header + @'
[BASE]
value = "node"
description = "节点"
'@, $Utf8)
    foreach ($Case in @(
        @('.var', 'home world'),
        @('sample/.var', 'tree world'),
        @('sample/group/.var', 'group branch'),
        @('sample/group/probe/.var', 'node branch')
    )) {
        $Query = Invoke-OnzoaCapturedProcess @Options -Arguments @($Case[0], 'GREETING')
        if ($Query.ExitCode -ne 0 -or $Query.Error -or
            -not $Query.Output.StartsWith("GREETING = $($Case[1])") -or
            -not $Query.Output.Contains('var.toml')) {
            throw "Variable query failed at $($Case[0]): $($Query.Error) $($Query.Output)"
        }
    }
    # The same resident Host must use each request's directory, including literal placeholders.
    $Caller = Join-Path $TestRoot '调用 目录 ${BASE}'
    [void][IO.Directory]::CreateDirectory($Caller)
    foreach ($Directory in $TestRoot, $Caller) {
        $Options.WorkingDirectory = $Directory
        $Query = Invoke-OnzoaCapturedProcess @Options -Arguments @('.var', 'ONZOA_CWD')
        if ($Query.ExitCode -ne 0 -or $Query.Error -or
            ($Query.Output -split '\r?\n')[0] -cne "ONZOA_CWD = $Directory") {
            throw "Unexpected caller directory: $($Query.Output) $($Query.Error)"
        }
    }
    $Preview = Invoke-OnzoaCapturedProcess @Options -Arguments @('sample/group/probe/.var')
    $Unknown = Invoke-OnzoaCapturedProcess @Options -Arguments @('.var', 'PATH')
    $Help = Invoke-OnzoaCapturedProcess @Options -Arguments @('sample/.help', '4')
    if ($Preview.ExitCode -ne 0 -or -not $Preview.Output.Contains('节点') -or
        -not $Preview.Output.Contains("ONZOA_CWD = $Caller") -or
        -not $Preview.Output.Contains('run\<RunId>\sample\group\probe\output') -or
        $Unknown.ExitCode -ne 1 -or $Unknown.Output -or $Help.ExitCode -ne 0 -or
        @(Get-ChildItem $Runs -Directory).Count -ne $Count) {
        throw "Invalid variable preview, ambient lookup or Run count: $($Preview.Output) $($Preview.Error)"
    }

    # Querying a node above required neither a skill declaration nor a script.
    [IO.File]::Copy((Join-Path $Tree 'hello\skill.toml'), (Join-Path $Node 'skill.toml'))
    [IO.File]::WriteAllLines((Join-Path $Implementation 'main.ps1'), [string[]]@(
        'if ($env:SUFFIX -or $env:ONZOA_WORK -ne $PWD.Path) { exit 8 }'
        'if ($env:ONZOA_USER_ID -cne "admin" -or $env:ONZOA_TREE_ID -cne "sample") { exit 9 }'
        'if ($env:ONZOA_OUTPUT -ne (Join-Path $PWD "output")) { exit 10 }'
        'if ($env:ONZOA_CWD -cne $args[1] -or $env:ONZOA_CWD -eq $PWD.Path) { exit 11 }'
        '[Console]::Write("$env:GREETING|$env:ONZOA_RUN_ID|$($args[0])")'
    ), [Text.UTF8Encoding]::new($true))
    $Call = Invoke-OnzoaCapturedProcess @Options -Arguments @('sample/group/probe', '${BASE}', $Caller)
    $Id = [regex]::Match($Call.Error, '^\[RUN\] ([a-f0-9]{32})$')
    if ($Call.ExitCode -ne 0 -or -not $Id.Success -or
        $Call.Output -cne ('node branch|' + $Id.Groups[1].Value + '|${BASE}')) {
        throw "Invalid variable environment: $($Call.ExitCode) $($Call.Error) $($Call.Output)"
    }

    $Greeting = Join-Path $Group 'greet'
    [void][IO.Directory]::CreateDirectory($Greeting)
    [IO.File]::WriteAllLines((Join-Path $Greeting 'skill.toml'), [string[]]@(
        'schema = "onzoa.skill/v2"'
        'tool = "onzoa/templates/helloworld"'
        ('version = "{0}"' -f $HelloworldVersion)
        'executable = "helloworld.exe"'
        'arguments = ["${GREETING} at ${ONZOA_CWD}"]'
    ), $Utf8)
    $Result = Invoke-OnzoaCapturedProcess @Options -Arguments @('sample/group/greet')
    if ($Result.ExitCode -ne 0 -or $Result.Output -cne "Hello, group branch at $Caller!") {
        throw "Invalid fixed argument: $($Result.Output) $($Result.Error)"
    }
    $Record = Get-Content (Join-Path $Runs ($Result.Error.Substring(6) + '\run.json')) -Raw | ConvertFrom-Json
    if ((-join [char[]]$Record.argumentsUtf16[0]) -cne "group branch at $Caller") {
        throw 'Run record did not preserve expanded arguments'
    }
    [IO.File]::WriteAllText($NodeVars, $Header + @'
BASE = "${GREETING}"
'@, $Utf8)
    foreach ($Target in 'sample/group/probe/.var','sample/group/probe') {
        $Invalid = Invoke-OnzoaCapturedProcess @Options -Arguments @($Target)
        if ($Invalid.ExitCode -ne 1 -or $Invalid.Error -notmatch 'variable cycle' -or
            @(Get-ChildItem $Runs -Directory).Count -ne ($Count + 2)) {
            throw "Invalid variable cycle handling: $($Invalid.Error)"
        }
    }
}
