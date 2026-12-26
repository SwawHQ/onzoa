function Test-OnzoaLocalSync {
    param([string]$TestRoot, [string]$UserCliPath, [string]$Version, [string]$Platform)

    $Library = Join-Path $TestRoot 'admin\tool'
    $InputRoot = Join-Path $TestRoot '本地 发布'
    $Bundle = Join-Path $InputRoot 'tool bundle'
    $Standard = Join-Path $Bundle 'a'
    $Short = Join-Path $Bundle 'b\compiler'
    $Utf8 = [Text.UTF8Encoding]::new($false)
    $Options = @{ Executable = $UserCliPath; WorkingDirectory = $InputRoot; TimeoutSeconds = 30 }
    $Hello = Join-Path $Library "onzoa\templates\helloworld\$Platform\$Version"
    $StandardTarget = Join-Path $Library "demo\local\hello\$Platform\1.0.0"
    $ShortTarget = Join-Path $Library '_\sample_x64\1.0.0'
    $Pointer = Join-Path $TestRoot "admin\host\current.$Platform"
    $Selection = [IO.File]::ReadAllText($Pointer)

    foreach ($Directory in $Standard, $Short) {
        [void][IO.Directory]::CreateDirectory((Join-Path $Directory 'Bin Files'))
        [IO.File]::Copy((Join-Path $Hello 'helloworld.exe'), (Join-Path $Directory 'Bin Files\hello.exe'))
        # A nested manifest belongs to the program. It must be hashed, never discovered.
        [IO.File]::WriteAllText((Join-Path $Directory 'Bin Files\onzoa.tool.json'), 'nested', $Utf8)
        [IO.File]::WriteAllText((Join-Path $Directory 'Bin Files.txt'), 'root', $Utf8)
        [IO.File]::WriteAllText((Join-Path $Directory '说明.txt'), '中文', $Utf8)
        $Records = @(Get-OnzoaToolFileRecords -Root $Directory -ControlledRoot $TestRoot)
        $Manifest = [ordered]@{
            schema = 'onzoa.tool/v4'
            tool = $(if ($Directory -ceq $Standard) { 'demo/local/hello' } else { '_/sample_x64' })
            version = '1.0.0'
            platformTargetId = $Platform
            metadata = @{ label = 'original' }
            inventory = Get-OnzoaFileInventorySummary -Records $Records -Description 'sync fixture'
        }
        [IO.File]::WriteAllText((Join-Path $Directory 'onzoa.tool.json'),
            ($Manifest | ConvertTo-Json -Depth 8), $Utf8)
    }
    $ShortManifest = Join-Path $Short 'onzoa.tool.json'
    $Original = [IO.File]::ReadAllText($ShortManifest)
    $BadCases = @(
        $Original.Replace('_/sample_x64', ('demo/local/' + ('z' * 256))),
        $Original.Replace($Platform, 'other-platform'),
        $Original.Replace('_/sample_x64', '../escape/hello'),
        $Original.Replace('onzoa.tool/v4', 'onzoa.tool/v3'),
        $Original.Replace('"metadata"', '"executables"'),
        $Original.Replace('_/sample_x64', 'demo/local/hello').Replace('original', 'different')
    )
    foreach ($Bad in $BadCases) {
        [IO.File]::WriteAllText($ShortManifest, $Bad, $Utf8)
        $Rejected = Invoke-OnzoaCapturedProcess @Options -Arguments @('.sync', $Bundle)
        if ($Rejected.ExitCode -ne 1 -or $Rejected.Output -or
            [IO.Directory]::Exists($StandardTarget) -or [IO.Directory]::Exists($ShortTarget)) {
            throw "Invalid bundle changed the library: $($Rejected.Output) $($Rejected.Error)"
        }
    }
    [IO.File]::WriteAllText($ShortManifest, $Original, $Utf8)
    $Resource = Join-Path $Short 'Bin Files.txt'
    [IO.File]::WriteAllText($Resource, 'bad!', $Utf8)
    $Rejected = Invoke-OnzoaCapturedProcess @Options -Arguments @('.sync', $Bundle)
    if ($Rejected.ExitCode -ne 1 -or $Rejected.Error -notmatch 'SHA-256 mismatch' -or
        [IO.Directory]::Exists($StandardTarget) -or [IO.Directory]::Exists($ShortTarget)) {
        throw "Tampered bundle was not rejected before publication: $($Rejected.Error)"
    }
    [IO.File]::WriteAllText($Resource, 'root', $Utf8)
    $VersionRoot = Split-Path -Parent $StandardTarget
    [void][IO.Directory]::CreateDirectory((Join-Path $VersionRoot 'latest'))
    [IO.File]::WriteAllText((Join-Path $VersionRoot 'desktop.ini'), 'extra', $Utf8)
    $Installed = Invoke-OnzoaCapturedProcess @Options -Arguments @('.sync', '.\tool bundle')
    if ($Installed.ExitCode -ne 0 -or -not (Test-OnzoaRunAnnouncement $Installed.Error) -or
        -not $Installed.Output.Contains("[INSTALLED] demo/local/hello 1.0.0 $Platform") -or
        -not $Installed.Output.Contains("[INSTALLED] _/sample_x64 1.0.0 $Platform") -or
        -not [IO.File]::Exists((Join-Path $StandardTarget 'Bin Files\hello.exe')) -or
        -not [IO.File]::Exists((Join-Path $ShortTarget 'Bin Files\onzoa.tool.json'))) {
        throw "Local sync failed: $($Installed.Output) $($Installed.Error)"
    }
    $Run = Join-Path $TestRoot ('admin\run\' + $Installed.Error.Substring(6) + '\run.json')
    $Record = [IO.File]::ReadAllText($Run) | ConvertFrom-Json
    if ($Record.target.skillPath -cne 'admin/tool/sync' -or $Record.target.method -cne 'node') {
        throw 'Local sync did not use the ordinary Core skill.'
    }
    $Repeated = Invoke-OnzoaCapturedProcess @Options -Arguments @('core/admin/tool/sync', $Short)
    if ($Repeated.ExitCode -ne 0 -or $Repeated.Output -cne "[REUSED] _/sample_x64 1.0.0 $Platform") {
        throw "Cannot reuse installed tool: $($Repeated.Output) $($Repeated.Error)"
    }

    $Node = Join-Path $TestRoot 'admin\tree\sample\imported'
    [void][IO.Directory]::CreateDirectory($Node)
    [IO.File]::WriteAllText((Join-Path $Node 'skill.toml'), @'
schema = "onzoa.skill/v4"
tool = "demo/local/hello"
version = "1.0.0"
executable = "Bin Files/hello.exe"
arguments = ["Sync"]
'@, $Utf8)
    $Check = Invoke-OnzoaCapturedProcess @Options -Arguments @('sample/imported/.sync/check')
    if ($Check.ExitCode -ne 0 -or -not $Check.Output.Contains('1 checked, 0 failed')) {
        throw "Cannot select installed tool alongside unrelated entries: $($Check.Output)"
    }
    $Call = Invoke-OnzoaCapturedProcess @Options -Arguments @('sample/imported')
    if ($Call.ExitCode -ne 0 -or $Call.Output -cne 'Hello, Sync!') {
        throw "Cannot execute imported tool: $($Call.Output) $($Call.Error)"
    }

    $Run = Join-Path $TestRoot ('admin\run\' + $Call.Error.Substring(6) + '\run.json')
    $Record = [IO.File]::ReadAllText($Run) | ConvertFrom-Json
    if ($Record.toolRelease.executable -cne 'Bin Files/hello.exe' -or
        $null -ne $Record.toolRelease.PSObject.Properties['declaredInventorySha256']) {
        throw 'The Run must record the release-relative executable path.'
    }
    # Damage only this test installation. Running still resolves the path, checking rejects it.
    $ManifestPath = Join-Path $StandardTarget 'onzoa.tool.json'
    $Saved = [IO.File]::ReadAllBytes($ManifestPath)
    try {
        [IO.File]::Delete($ManifestPath)
        $Call = Invoke-OnzoaCapturedProcess @Options -Arguments @('sample/imported')
        $Check = Invoke-OnzoaCapturedProcess @Options -Arguments @('sample/imported/.sync/check')
        if ($Call.ExitCode -ne 0 -or $Call.Output -cne 'Hello, Sync!' -or
            $Check.ExitCode -ne 1 -or -not $Check.Output.Contains('onzoa.tool.json')) {
            throw "Unexpected manifest dependency: $($Call.Error) $($Check.Output)"
        }
    } finally {
        [IO.File]::WriteAllBytes($ManifestPath, $Saved)
    }

    [IO.File]::WriteAllText($ShortManifest, $Original.Replace('original', 'different'), $Utf8)
    $Conflict = Invoke-OnzoaCapturedProcess @Options -Arguments @('.sync', $Short)
    if ($Conflict.ExitCode -ne 1 -or $Conflict.Error -notmatch 'conflicting manifest' -or
        [IO.File]::ReadAllText((Join-Path $ShortTarget 'onzoa.tool.json')) -cne $Original) {
        throw "Same-version conflict altered the release: $($Conflict.Error)"
    }
    [IO.File]::WriteAllText($ShortManifest, $Original, $Utf8)
    $InstalledFile = Join-Path $ShortTarget 'Bin Files.txt'
    [IO.File]::WriteAllText($InstalledFile, 'bad!', $Utf8)
    $Damaged = Invoke-OnzoaCapturedProcess @Options -Arguments @('.sync', $Short)
    if ($Damaged.ExitCode -ne 1 -or $Damaged.Error -notmatch 'cannot be reused' -or
        [IO.File]::ReadAllText($InstalledFile) -cne 'bad!' -or
        [IO.File]::ReadAllText($Pointer) -cne $Selection -or
        @(Get-ChildItem -LiteralPath $Library -Filter '.sync-*.tmp' -Force).Count -ne 0) {
        throw "Invalid conflict handling, pointer change or leftover stage: $($Damaged.Error)"
    }
    Write-Host '[PASS] local Tool Release sync' -ForegroundColor Green
}
