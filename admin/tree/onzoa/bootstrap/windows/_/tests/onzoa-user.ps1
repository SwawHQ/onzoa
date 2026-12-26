Set-StrictMode -Version 2.0

function Test-OnzoaRunAnnouncement {
    param([Parameter(Mandatory = $true)][string]$Value)

    return $Value -cmatch '^\[RUN\] [a-f0-9]{32}$'
}

function Test-OnzoaHostEndpointIsolation {
    param([string]$OnzoaRoot, [string]$UserId)

    # Reproduce the legacy endpoint suffix for this physical test root.
    $Hash = [bigint]::Parse('14695981039346656037')
    foreach ($Unit in ($OnzoaRoot + [char]0 + $UserId).ToCharArray()) {
        $Code = [int]$Unit
        if ($Code -ge 65 -and $Code -le 90) { $Code += 32 }
        $Hash = (($Hash -bxor $Code) * 1099511628211) -band [bigint][uint64]::MaxValue
    }
    $Suffix = '{0:x16}-{1}' -f [uint64]$Hash, $UserId

    # Block older endpoints before cold start. Inbound-only pipes reject
    # a CLI attempting to connect to a legacy duplex endpoint.
    $Legacy = [Collections.Generic.List[IDisposable]]::new()
    try {
        foreach ($Version in 'v3', 'v4', 'v5', 'v6') {
            $Legacy.Add([Threading.Mutex]::new($false, "Local\onzoa-host-$Version-$Suffix"))
            $Legacy.Add([IO.Pipes.NamedPipeServerStream]::new(
                "onzoa-$Version-$Suffix", [IO.Pipes.PipeDirection]::In, 1
            ))
        }
        $Help = Invoke-OnzoaCapturedProcess `
            -Executable (Join-Path $OnzoaRoot "$UserId.exe") `
            -Arguments @('core/.help') `
            -WorkingDirectory $OnzoaRoot `
            -TimeoutSeconds 30
        if ($Help.ExitCode -ne 0 -or $Help.Output -cnotmatch '^core ' -or
            -not [string]::IsNullOrEmpty($Help.Error)) {
            throw "Host cold start failed with occupied v3 through v6 endpoints: $($Help.Error)"
        }
    } finally {
        foreach ($Handle in $Legacy) { $Handle.Dispose() }
    }
}

function Test-OnzoaUserCreation {
    param(
        [Parameter(Mandatory = $true)][string]$TestRoot,
        [Parameter(Mandatory = $true)][string]$ToolAdminRoot,
        [Parameter(Mandatory = $true)][object]$AdminHost,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId,
        [Parameter(Mandatory = $true)][string]$HostToolVersion
    )

    $OnzoaRoot = $TestRoot
    $CreateAlice = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/admin/user/create', 'alice') `
        -WorkingDirectory $OnzoaRoot `
        -TimeoutSeconds 30
    $AliceHome = Join-Path $OnzoaRoot 'alice'
    $AliceCli = Join-Path $OnzoaRoot 'alice.exe'
    $AliceRecordPath = Join-Path $AliceHome 'user.json'
    $AliceRecord = Read-OnzoaJsonFile `
        -Path $AliceRecordPath `
        -Description 'Alice Onzoa User record'
    Assert-OnzoaObjectFields `
        -Value $AliceRecord `
        -Expected @('schema', 'userId', 'lifecycle', 'userCli') `
        -Description 'Alice Onzoa User record'
    Assert-OnzoaObjectFields `
        -Value $AliceRecord.userCli `
        -Expected @('length', 'sha256') `
        -Description 'Alice User CLI identity'
    $AlicePointerPath = Join-Path $AliceHome (
        'host\current.' + $PlatformTargetId
    )
    if ($CreateAlice.ExitCode -ne 0 -or
        -not [string]::IsNullOrEmpty($CreateAlice.Output) -or
        -not (Test-OnzoaRunAnnouncement -Value $CreateAlice.Error) -or
        [string]$AliceRecord.schema -cne 'onzoa.user/v1' -or
        [string]$AliceRecord.userId -cne 'alice' -or
        [string]$AliceRecord.lifecycle -cne 'active' -or
        -not [IO.File]::Exists($AliceCli) -or
        [long]$AliceRecord.userCli.length -ne
            (Get-Item -LiteralPath $AliceCli -Force).Length -or
        [string]$AliceRecord.userCli.sha256 -cne
            (Get-OnzoaFileSha256 -Path $AliceCli) -or
        (Get-OnzoaFileSha256 -Path $AliceCli) -cne
            (Get-OnzoaFileSha256 -Path $AdminHost.UserCliPath) -or
        [IO.File]::ReadAllText($AlicePointerPath).TrimEnd("`r", "`n") -cne
            $HostToolVersion -or
        -not [IO.File]::Exists((Join-Path $AliceHome `
            'tree\core\admin\user\create\skill.toml')) -or
        [IO.Directory]::Exists((Join-Path $AliceHome 'tree\sample')) -or
        [IO.Directory]::Exists((Join-Path $AliceHome 'tree\onzoa')) -or
        -not [IO.File]::Exists((Join-Path $ToolAdminRoot 'user.lock'))) {
        throw 'Admin User creation did not publish a complete active Alice.'
    }
    Test-OnzoaHostEndpointIsolation -OnzoaRoot $OnzoaRoot -UserId alice
    $AliceCheck = Invoke-OnzoaCapturedProcess -Executable $AliceCli `
        -WorkingDirectory $OnzoaRoot -Arguments @('.sync/check') -TimeoutSeconds 30
    if ($AliceCheck.ExitCode -ne 0 -or $AliceCheck.Error -or
        -not $AliceCheck.Output.EndsWith('4 checked, 0 failed') -or
        (Test-Path -LiteralPath (Join-Path $AliceHome 'run'))) {
        throw 'User check must see only the copied Core tree and must not create a Run.'
    }
    $AliceHello = Invoke-OnzoaCapturedProcess `
        -Executable $AliceCli `
        -Arguments @('core/helloworld', 'Alice') `
        -WorkingDirectory $OnzoaRoot `
        -TimeoutSeconds 30
    if ($AliceHello.ExitCode -ne 0 -or
        $AliceHello.Output -cne 'Hello, Alice!' -or
        -not (Test-OnzoaRunAnnouncement -Value $AliceHello.Error)) {
        throw 'Alice User CLI did not invoke her copied Core Skill Tree.'
    }
    $RunId = $AliceHello.Error.Substring(6)
    if (-not [IO.File]::Exists((Join-Path $AliceHome "run\$RunId\run.json")) -or
        -not [IO.Directory]::Exists((Join-Path $AliceHome "run\$RunId\core\helloworld"))) {
        throw 'Alice run record or working directory is missing.'
    }
    foreach ($Name in 'trees', 'tools', 'runs') {
        if ((Test-Path -LiteralPath (Join-Path $AliceHome $Name)) -or
            (Test-Path -LiteralPath (Join-Path $ToolAdminRoot $Name))) {
            throw "Unexpected legacy user directory: $Name"
        }
    }

    [void][IO.Directory]::CreateDirectory(
        (Join-Path $ToolAdminRoot 'tree\core\later')
    )
    $AliceRecordHash = Get-OnzoaFileSha256 -Path $AliceRecordPath
    $RepeatAlice = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/admin/user/create', 'alice') `
        -WorkingDirectory $OnzoaRoot `
        -TimeoutSeconds 30
    if ($RepeatAlice.ExitCode -ne 0 -or
        -not [string]::IsNullOrEmpty($RepeatAlice.Output) -or
        -not (Test-OnzoaRunAnnouncement -Value $RepeatAlice.Error) -or
        (Get-OnzoaFileSha256 -Path $AliceRecordPath) -cne
            $AliceRecordHash -or
        [IO.Directory]::Exists((Join-Path $AliceHome 'tree\core\later'))) {
        throw 'Repeated Onzoa User creation was not an independent no-op.'
    }

    $CreateRecover = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/admin/user/create', 'recover') `
        -WorkingDirectory $OnzoaRoot `
        -TimeoutSeconds 30
    $RecoverHome = Join-Path $OnzoaRoot 'recover'
    $RecoverCli = Join-Path $OnzoaRoot 'recover.exe'
    $RecoverRecordPath = Join-Path $RecoverHome 'user.json'
    $RecoverRecord = Read-OnzoaJsonFile `
        -Path $RecoverRecordPath `
        -Description 'Recover Onzoa User record'
    $RecoverRecord.lifecycle = 'creating'
    [IO.File]::WriteAllText(
        $RecoverRecordPath,
        (($RecoverRecord | ConvertTo-Json -Depth 8) + "`n"),
        [Text.UTF8Encoding]::new($false)
    )
    $InactiveRecover = Invoke-OnzoaCapturedProcess `
        -Executable $RecoverCli `
        -Arguments @('core/helloworld') `
        -WorkingDirectory $OnzoaRoot `
        -TimeoutSeconds 30
    [IO.File]::Delete($RecoverCli)
    $ResumeRecover = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/admin/user/create', 'recover') `
        -WorkingDirectory $OnzoaRoot `
        -TimeoutSeconds 30
    $RecoveredRecord = Read-OnzoaJsonFile `
        -Path $RecoverRecordPath `
        -Description 'recovered Onzoa User record'
    if ($CreateRecover.ExitCode -ne 0 -or $InactiveRecover.ExitCode -ne 1 -or
        -not [string]::IsNullOrEmpty($InactiveRecover.Output) -or
        $InactiveRecover.Error -cnotmatch '^\[ERROR\] Cannot connect' -or
        $ResumeRecover.ExitCode -ne 0 -or
        [string]$RecoveredRecord.lifecycle -cne 'active' -or
        -not [IO.File]::Exists($RecoverCli)) {
        throw 'Onzoa User lifecycle recovery or inactive Host gate failed.'
    }

    $CreateBob = Invoke-OnzoaCapturedProcess `
        -Executable $AliceCli `
        -Arguments @('core/admin/user/create', 'bob') `
        -WorkingDirectory $OnzoaRoot `
        -TimeoutSeconds 30
    $BobRecord = Read-OnzoaJsonFile `
        -Path (Join-Path $OnzoaRoot 'bob\user.json') `
        -Description 'Bob Onzoa User record'
    if ($CreateBob.ExitCode -ne 0 -or
        [string]$BobRecord.lifecycle -cne 'active') {
        throw 'Issue 53 must not introduce special Admin tool authorization.'
    }
}
