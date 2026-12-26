function Test-OnzoaScriptInvocation {
    param(
        [Parameter(Mandatory = $true)][string]$TestRoot,
        [Parameter(Mandatory = $true)][string]$UserCliPath,
        [Parameter(Mandatory = $true)][string]$DevVersion
    )

    $Node = Join-Path $TestRoot 'admin\tree\sample\hello'
    $Implementation = Join-Path $Node '_'
    [void][IO.Directory]::CreateDirectory((Join-Path $Implementation 'Hidden Sources'))
    [IO.File]::WriteAllLines((Join-Path $Node 'skill.toml'), [string[]]@(
        'schema = "onzoa.skill/v4"'
        'tool = "onzoa/core/dev"'
        ('version = "{0}"' -f $DevVersion)
        'executable = "onzoa-dev.exe"'
        'script = "main.ps1"'
        'arguments = ["dev/windows-powershell"]'
    ))
    $Runs = Join-Path $TestRoot 'admin\run'
    $InitialCount = @(Get-ChildItem -LiteralPath $Runs -Directory).Count
    $ProcessOptions = @{
        Executable = $UserCliPath
        WorkingDirectory = $TestRoot
        TimeoutSeconds = 30
    }
    $Help = Invoke-OnzoaCapturedProcess @ProcessOptions -Arguments @('sample/.help', '64')
    $Missing = Invoke-OnzoaCapturedProcess @ProcessOptions -Arguments @('sample/hello')
    if ($Help.ExitCode -ne 0 -or $Help.Output -cnotmatch 'sample/hello\s+# \[run\]' -or
        $Help.Output.Contains('Hidden') -or $Missing.ExitCode -ne 1 -or
        @(Get-ChildItem -LiteralPath $Runs -Directory).Count -ne $InitialCount) {
        throw "Unexpected script help or missing script result: $($Help.Output) $($Help.Error) $($Missing.Error)"
    }

    [IO.File]::WriteAllLines((Join-Path $Implementation 'main.ps1'), [string[]]@(
        '[Console]::Write([string]::Join("|", [string[]]$args))'
        '[IO.File]::WriteAllText((Join-Path $PWD "result.txt"), "ok")'
        'exit 7'
    ), [Text.UTF8Encoding]::new($true))
    $Result = Invoke-OnzoaCapturedProcess @ProcessOptions -Arguments @(
        'sample/hello', 'space value', 'a&b'
    )
    $Run = [regex]::Match($Result.Error, '^\[RUN\] ([a-f0-9]{32})$')
    if ($Result.ExitCode -ne 7 -or $Result.Output -cne 'space value|a&b' -or -not $Run.Success) {
        throw "Script arguments or exit code changed: $($Result.ExitCode) $($Result.Output) $($Result.Error)"
    }
    $RunRoot = Join-Path $Runs $Run.Groups[1].Value
    $Record = Get-Content -LiteralPath (Join-Path $RunRoot 'run.json') -Raw | ConvertFrom-Json
    if ($Record.target.skillTreeId -cne 'sample' -or $Record.target.skillPath -cne 'hello' -or
        $Record.toolRelease.tool -cne 'onzoa/core/dev' -or
        $Record.result.exitCode -ne 7 -or @($Record.argumentsUtf16).Count -ne 4 -or
        -not [IO.File]::Exists((Join-Path $RunRoot 'sample\hello\result.txt'))) {
        throw 'Invalid script Run or working directory.'
    }
}
